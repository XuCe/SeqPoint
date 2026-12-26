package main

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"maps"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

func (g *gateway) manage(form url.Values) (string, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	action := form.Get("action")
	if action == "reload_registry" {
		return "", g.reloadRegistry()
	}
	if g.registryFailed {
		return "", fmt.Errorf("注册表写盘异常，请检查磁盘空间后点击「重新加载注册表」或重启容器")
	}
	next := gatewayRegistry{maps.Clone(g.registry.Invites), maps.Clone(g.registry.Vaults)}
	switch action {
	case "invite":
		now := time.Now()
		for k, t := range next.Invites {
			if !t.Expires.After(now) {
				delete(next.Invites, k)
			}
		}
		if len(next.Invites) >= 1024 {
			return "", fmt.Errorf("待用邀请已满")
		}
		days := 7
		if raw := form.Get("days"); raw != "" {
			parsed, err := strconv.Atoi(raw)
			if err != nil || (parsed != 1 && parsed != 7 && parsed != 30) {
				return "", fmt.Errorf("邀请有效期仅支持 1、7 或 30 天")
			}
			days = parsed
		}
		var secret [32]byte
		if _, err := rand.Read(secret[:]); err != nil {
			return "", fmt.Errorf("generate invite: %w", err)
		}
		token := hex.EncodeToString(secret[:])
		next.Invites[ticketHash(token)] = gatewayTicket{Expires: now.Add(time.Duration(days) * 24 * time.Hour)}
		if err := g.commit(next); err != nil {
			return "", err
		}
		return g.origin + "/invite#gw." + token, nil
	case "cancel":
		delete(next.Invites, form.Get("ticket"))
		return "", g.commit(next)
	case "clean_invites":
		now := time.Now()
		removed := 0
		for k, t := range next.Invites {
			if !t.Expires.After(now) {
				delete(next.Invites, k)
				removed++
			}
		}
		if removed == 0 {
			return "", nil
		}
		return "", g.commit(next)
	case "update":
		v, ok := next.Vaults[form.Get("vault")]
		if !ok {
			return "", fmt.Errorf("未知资料库")
		}
		mib, err := strconv.ParseInt(form.Get("quota"), 10, 64)
		if err != nil || mib < 1 || mib > 1<<30 {
			return "", fmt.Errorf("配额超出范围（需为 1–1073741824 MiB）")
		}
		v.QuotaBytes = mib << 20
		v.Paused = form.Get("paused") == "on"
		next.Vaults[v.VaultID] = v
		return "", g.saveVault(next, v)
	case "revoke_device":
		vaultID, device := form.Get("vault"), form.Get("device")
		v, ok := next.Vaults[vaultID]
		if !ok || v.Devices[device] == "" {
			return "", fmt.Errorf("未找到指定设备")
		}
		v.Revoked = maps.Clone(v.Revoked)
		v.Revoked[device] = true
		next.Vaults[vaultID] = v
		return "", g.saveVault(next, v)
	case "unrevoke_device":
		vaultID, device := form.Get("vault"), form.Get("device")
		v, ok := next.Vaults[vaultID]
		if !ok || v.Devices[device] == "" {
			return "", fmt.Errorf("未找到指定设备")
		}
		v.Revoked = maps.Clone(v.Revoked)
		delete(v.Revoked, device)
		next.Vaults[vaultID] = v
		return "", g.saveVault(next, v)
	case "delete_vault":
		vaultID := form.Get("vault")
		if _, ok := next.Vaults[vaultID]; !ok {
			return "", fmt.Errorf("未知资料库")
		}
		if len(vaultID) < 8 || form.Get("confirm") != vaultID[:8] {
			return "", fmt.Errorf("确认码不正确，请输入资料库 ID 的前 8 位字符")
		}
		delete(next.Vaults, vaultID)
		if err := g.commit(next); err != nil {
			return "", err
		}
		if prev := g.nodes[vaultID]; prev != nil {
			delete(g.nodes, vaultID)
			// 标记退休并移动到临时待删目录，避免 Windows 句柄占用或 Linux 并发写已解链目录。
			prev.retire()
		}
		prefix := vaultID + "/"
		for k := range g.seen {
			if strings.HasPrefix(k, prefix) {
				delete(g.seen, k)
			}
		}
		vaultDir := filepath.Join(g.directory, "vaults", vaultID)
		trashDir := filepath.Join(g.directory, "vaults", ".deleted-"+vaultID)
		if err := os.Rename(vaultDir, trashDir); err == nil {
			go func(dir string) {
				for range 20 {
					if os.RemoveAll(dir) == nil {
						return
					}
					time.Sleep(250 * time.Millisecond)
				}
			}(trashDir)
		} else if !os.IsNotExist(err) {
			if rmErr := os.RemoveAll(vaultDir); rmErr != nil {
				return "", fmt.Errorf("注册表已移除，但清理磁盘目录失败：%w", rmErr)
			}
		}
		return "", nil
	default:
		return "", fmt.Errorf("未知操作")
	}
}
