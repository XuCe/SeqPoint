package main

import (
	"crypto/sha256"
	"crypto/subtle"
	"fmt"
	"html/template"
	"net/http"
	"net/netip"
	"sort"
	"sync"
	"time"
)

var adminPage = template.Must(template.New("admin").Parse(`<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>序点同步网关 · 管理后台</title>
<style>
:root{
  --paper:#FAF7F0;--chrome:#F2EDE2;--raised:#FFFDF9;
  --accent:#F3C64F;--accent-ink:#7A5300;--accent-soft:#FDF2D0;
  --ink:#221E17;--muted:#6E6557;--line:#E6DFCF;
  --ok:#2E7D5B;--ok-soft:#E7F4EE;--danger:#B43C2F;--danger-soft:#FCECE9;
}
*{box-sizing:border-box}
body{margin:0;background:var(--paper);color:var(--ink);font:14.5px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif;padding:24px 16px 64px}
.wrap{max-width:980px;margin:0 auto}
header{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:14px;padding-bottom:18px;border-bottom:1px solid var(--line);margin-bottom:22px}
.brand{display:flex;align-items:center;gap:12px}
.mark{width:34px;height:34px;border-radius:10px;background:var(--accent);display:grid;place-items:center;color:var(--ink)}
h1{margin:0;font-family:Georgia,"Noto Serif SC","Songti SC",serif;font-size:24px;line-height:1.25}
h2{margin:0 0 12px;font-family:Georgia,"Noto Serif SC","Songti SC",serif;font-size:18px;display:flex;align-items:center;gap:8px}
.sub{font-size:12.5px;color:var(--muted);font-family:ui-monospace,SFMono-Regular,Consolas,monospace}
.stats{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px;margin-bottom:22px}
@media(max-width:740px){.stats{grid-template-columns:repeat(2,minmax(0,1fr))}}
.stat{background:var(--raised);border:1px solid var(--line);border-radius:14px;padding:14px 16px}
.stat-label{font-size:12px;color:var(--muted);margin-bottom:4px}
.stat-val{font-size:19px;font-weight:700;font-family:ui-monospace,SFMono-Regular,Consolas,monospace}
.stat-note{font-size:12px;color:var(--muted);margin-top:2px}
.card{background:var(--raised);border:1px solid var(--line);border-radius:16px;padding:20px;margin-bottom:18px}
.banner{padding:12px 16px;border-radius:12px;margin-bottom:18px;font-size:13.5px;border:1px solid transparent;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px}
.banner.danger{background:var(--danger-soft);color:var(--danger);border-color:#ECC2BC}
.banner.ok{background:var(--ok-soft);color:var(--ok);border-color:#B7DEC9}
.invite-result{display:grid;grid-template-columns:168px 1fr;gap:18px;align-items:center;background:var(--accent-soft);border:1px solid #EBD18A;border-radius:14px;padding:16px;margin:14px 0}
@media(max-width:600px){.invite-result{grid-template-columns:1fr}.qr-slot{justify-self:center}}
.qr-slot{background:#FFFDF9;border:1px solid var(--line);border-radius:10px;padding:8px;width:166px;height:166px;display:flex;align-items:center;justify-content:center}
.qr-slot svg{width:150px;height:150px;display:block}
.row{display:flex;flex-wrap:wrap;align-items:center;gap:10px}
.between{justify-content:space-between}
input[type=text],input[type=number],select{border:1px solid var(--line);border-radius:9px;background:var(--paper);color:var(--ink);padding:7px 10px;font:inherit;font-size:13.5px}
input[readonly]{font-family:ui-monospace,SFMono-Regular,Consolas,monospace;font-size:12.5px}
.btn{appearance:none;border:1px solid var(--line);background:var(--chrome);color:var(--ink);padding:7px 13px;border-radius:9px;font:inherit;font-size:13px;font-weight:600;cursor:pointer;display:inline-flex;align-items:center;gap:5px}
.btn-primary{background:var(--ink);color:var(--paper);border-color:var(--ink)}
.btn-accent{background:var(--accent);color:var(--ink);border-color:#DFB23B}
.btn-danger{background:var(--danger-soft);color:var(--danger);border-color:#ECC2BC}
.btn-sm{padding:4px 10px;font-size:12.5px}
.badge{display:inline-flex;align-items:center;padding:2px 9px;border-radius:999px;font-size:12px;font-weight:600;border:1px solid transparent}
.badge-ok{background:var(--ok-soft);color:var(--ok);border-color:#B7DEC9}
.badge-warn{background:var(--accent-soft);color:var(--accent-ink);border-color:#EBD18A}
.badge-danger{background:var(--danger-soft);color:var(--danger);border-color:#ECC2BC}
.badge-muted{background:var(--chrome);color:var(--muted);border-color:var(--line)}
.ticket{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;padding:9px 0;border-top:1px solid var(--line);font-size:13px}
.mono{font-family:ui-monospace,SFMono-Regular,Consolas,monospace}
.vault{border:1px solid var(--line);border-radius:14px;padding:16px;margin-top:12px;background:var(--paper)}
.progress{height:8px;border-radius:999px;background:var(--chrome);overflow:hidden;margin:10px 0 6px}
.progress>div{height:100%;border-radius:999px;background:var(--ok)}
.progress.warn>div{background:#D99B1E}
.progress.danger>div{background:var(--danger)}
details{margin-top:12px;border-top:1px dashed var(--line);padding-top:10px}
summary{cursor:pointer;font-size:13px;font-weight:600;color:var(--muted);user-select:none}
.dev-table{width:100%;border-collapse:collapse;margin-top:10px;font-size:12.5px}
.dev-table th,.dev-table td{text-align:left;padding:7px 8px;border-bottom:1px solid var(--line);vertical-align:middle}
.dev-table th{color:var(--muted);font-weight:600}
.muted{color:var(--muted);font-size:12.5px}
.danger-zone{background:var(--danger-soft);border:1px solid #ECC2BC;border-radius:10px;padding:12px;margin-top:10px}
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div class="brand">
      <div class="mark" aria-hidden="true">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v3m0 12v3M3 12h3m12 0h3"/><circle cx="12" cy="12" r="4"/></svg>
      </div>
      <div>
        <h1>序点同步网关</h1>
        <div class="row" style="gap:6px">
          <span class="sub">{{.Origin}}</span>
          <button type="button" class="btn btn-sm" onclick="copyText('{{.Origin}}', this)">复制地址</button>
        </div>
      </div>
    </div>
    <span class="badge {{if .RegistryFailed}}badge-danger{{else}}badge-ok{{end}}">
      {{if .RegistryFailed}}注册表异常{{else}}运行正常{{end}}
    </span>
  </header>

  {{if .RegistryFailed}}
  <div class="banner danger">
    <div>注册表写盘异常，网关已暂停登记与传输。请确认磁盘空间充足后点击修复。</div>
    <form method="post" style="margin:0"><button class="btn btn-danger" name="action" value="reload_registry">重新加载注册表</button></form>
  </div>
  {{end}}
  {{if .Error}}<div class="banner danger"><div>{{.Error}}</div></div>{{end}}
  {{if .Notice}}<div class="banner ok"><div>{{.Notice}}</div></div>{{end}}

  <section class="stats">
    <div class="stat">
      <div class="stat-label">资料库</div>
      <div class="stat-val">{{len .Vaults}}</div>
      <div class="stat-note">授权设备 {{.TotalActiveDevices}} 台</div>
    </div>
    <div class="stat">
      <div class="stat-label">待用邀请</div>
      <div class="stat-val">{{.ValidInviteCount}}</div>
      <div class="stat-note">{{if gt .ExpiredInviteCount 0}}含 {{.ExpiredInviteCount}} 份已过期{{else}}无过期票据{{end}}</div>
    </div>
    <div class="stat">
      <div class="stat-label">总已用空间</div>
      <div class="stat-val">{{.TotalUsedHuman}}</div>
      <div class="stat-note">临时配对信箱 {{.ActivePairBoxes}} 个</div>
    </div>
    <div class="stat">
      <div class="stat-label">磁盘剩余</div>
      <div class="stat-val">{{.DiskFreeHuman}}</div>
      <div class="stat-note">{{.RegionDBStatus}}</div>
    </div>
  </section>

  <section class="card">
    <div class="row between">
      <h2>开通邀请</h2>
      <form method="post" class="row" style="margin:0">
        <label class="muted">有效期
          <select name="days" aria-label="邀请有效期">
            <option value="7" selected>7 天</option>
            <option value="1">1 天</option>
            <option value="30">30 天</option>
          </select>
        </label>
        <button class="btn btn-accent" name="action" value="invite">生成七天有效邀请</button>
      </form>
    </div>

    {{if .Link}}
    <div class="invite-result">
      <div class="qr-slot">{{.LinkQR}}</div>
      <div>
        <div style="font-weight:700;margin-bottom:4px">首台设备开通邀请已生成</div>
        <div class="muted" style="margin-bottom:10px">将链接或二维码发给首台设备（支持手机序点「扫一扫」直接开通）。离开本页后无法再次查看明文。</div>
        <input id="generated-link" type="text" aria-label="邀请链接" readonly style="width:100%" onclick="this.select()" value="{{.Link}}">
        <div class="row" style="margin-top:10px">
          <button type="button" class="btn btn-primary" onclick="copyText(document.getElementById('generated-link').value, this)">一键复制邀请链接</button>
        </div>
      </div>
    </div>
    {{end}}

    <div class="row between" style="margin-top:14px">
      <span class="muted">待用票据列表（按到期时间排序）</span>
      {{if gt .ExpiredInviteCount 0}}
      <form method="post" style="margin:0">
        <button class="btn btn-sm" name="action" value="clean_invites">清理 {{.ExpiredInviteCount}} 份过期邀请</button>
      </form>
      {{end}}
    </div>

    {{range .Invites}}
    <div class="ticket">
      <div class="row" style="gap:8px">
        <code class="mono">{{printf "%.12s" .ID}}</code>
        {{if .Expired}}<span class="badge badge-danger">已过期</span>{{else}}<span class="badge badge-ok">有效</span>{{end}}
        <span class="muted">到期 {{.ExpiresLabel}}</span>
      </div>
      <form method="post" style="margin:0">
        <input type="hidden" name="ticket" value="{{.ID}}">
        <button class="btn btn-sm" name="action" value="cancel">取消邀请</button>
      </form>
    </div>
    {{else}}
    <p class="muted" style="margin:10px 0 0">当前没有未使用的开通邀请。</p>
    {{end}}
  </section>

  <section class="card">
    <h2>资料库</h2>
    {{range .Vaults}}
    <div class="vault">
      <div class="row between">
        <div class="row" style="gap:8px">
          <code class="mono" style="font-weight:700">{{.ID}}</code>
          <button type="button" class="btn btn-sm" onclick="copyText('{{.ID}}', this)">复制ID</button>
          {{if .Paused}}<span class="badge badge-warn">已暂停</span>{{else if .OverQuota}}<span class="badge badge-danger">配额超限</span>{{else}}<span class="badge badge-ok">运行中</span>{{end}}
        </div>
        <span class="muted">{{.Members}} 台已授权设备{{if gt .RevokedCount 0}} · {{.RevokedCount}} 台已撤销{{end}}</span>
      </div>

      <div class="progress {{.BarClass}}"><div style="width:{{.Percent}}%"></div></div>
      <div class="row between muted">
        <span>已用 {{.UsedHuman}}（{{.Bytes}} 字节）</span>
        <span>配额 {{.Quota}} MiB（{{.Percent}}%）</span>
      </div>

      <form method="post" class="row" style="margin-top:12px">
        <input type="hidden" name="vault" value="{{.ID}}">
        <label class="muted">配额 MiB <input type="number" min="1" name="quota" required value="{{.Quota}}" style="width:110px"></label>
        <label class="row muted" style="gap:5px;cursor:pointer"><input type="checkbox" name="paused" {{if .Paused}}checked{{end}}>暂停此空间</label>
        <button class="btn btn-primary btn-sm" name="action" value="update">保存</button>
      </form>

      <details>
        <summary>查看设备明细（{{len .Devices}}）</summary>
        <table class="dev-table">
          <thead><tr><th>设备</th><th>出口 IP / 地区</th><th>最近活跃</th><th>状态</th><th>操作</th></tr></thead>
          <tbody>
          {{range .Devices}}
            <tr>
              <td><div style="font-weight:600">{{.DisplayName}}</div><div class="mono muted">{{.ShortID}}</div></td>
              <td>{{if .IP}}<div class="mono">{{.IP}}</div>{{if .Region}}<div class="muted">{{.Region}}</div>{{end}}{{else}}<span class="muted">尚未上报</span>{{end}}</td>
              <td class="muted">{{.SeenLabel}}</td>
              <td>{{if .Revoked}}<span class="badge badge-danger">已撤销</span>{{else}}<span class="badge badge-ok">已授权</span>{{end}}</td>
              <td>
                {{if .Revoked}}
                <form method="post" style="margin:0">
                  <input type="hidden" name="vault" value="{{.VaultID}}">
                  <input type="hidden" name="device" value="{{.DeviceID}}">
                  <button class="btn btn-sm" name="action" value="unrevoke_device">解除撤销</button>
                </form>
                {{else}}
                <form method="post" style="margin:0" onsubmit="return confirm('确认撤销设备 {{.ShortID}} 的网关访问权限？')">
                  <input type="hidden" name="vault" value="{{.VaultID}}">
                  <input type="hidden" name="device" value="{{.DeviceID}}">
                  <button class="btn btn-danger btn-sm" name="action" value="revoke_device">撤销访问</button>
                </form>
                {{end}}
              </td>
            </tr>
          {{end}}
          </tbody>
        </table>
      </details>

      <details>
        <summary style="color:var(--danger)">危险操作：删除此资料库</summary>
        <div class="danger-zone">
          <div style="font-size:13px;margin-bottom:8px">此操作将永久删除服务器上该空间的全部密文文件与设备登记（不会删除各设备本地笔记）。请输入资料库 ID 前 8 位 <code class="mono">{{.ShortID}}</code> 确认：</div>
          <form method="post" class="row" style="margin:0">
            <input type="hidden" name="vault" value="{{.ID}}">
            <input type="text" name="confirm" placeholder="{{.ShortID}}" maxlength="8" required style="width:140px">
            <button class="btn btn-danger btn-sm" name="action" value="delete_vault">永久删除</button>
          </form>
        </div>
      </details>
    </div>
    {{else}}
    <p class="muted" style="margin:8px 0 0">首台设备开通后，资料库将显示在这里。</p>
    {{end}}
  </section>
</div>
<script>
if(window.history&&window.history.replaceState){window.history.replaceState(null,'',location.pathname);}
async function copyText(text, btn){
  const prev=btn.textContent;
  let ok=false;
  if(navigator.clipboard&&window.isSecureContext){
    try{await navigator.clipboard.writeText(text);ok=true;}catch(_){}
  }
  if(!ok){
    try{
      const ta=document.createElement('textarea');
      ta.value=text;ta.style.position='fixed';ta.style.opacity='0';
      document.body.appendChild(ta);ta.select();ok=document.execCommand('copy');ta.remove();
    }catch(_){}
  }
  btn.textContent=ok?'已复制':'复制失败';
  setTimeout(()=>{btn.textContent=prev;},1500);
}
</script>
</body>
</html>`))

type adminInvite struct {
	ID           string
	Expires      time.Time
	ExpiresLabel string
	Expired      bool
}

type adminDevice struct {
	VaultID     string
	DeviceID    string
	ShortID     string
	DisplayName string
	IP          string
	Region      string
	SeenLabel   string
	Revoked     bool
}

type adminVault struct {
	ID           string
	ShortID      string
	Members      int
	RevokedCount int
	Bytes, Quota int64
	UsedHuman    string
	Percent      int
	BarClass     string
	OverQuota    bool
	Paused       bool
	Devices      []adminDevice
}

type adminFailWindow struct {
	count int
	until time.Time
}

type adminLimiter struct {
	mu      sync.Mutex
	entries map[string]adminFailWindow
}

func (l *adminLimiter) allow(ip string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	w, ok := l.entries[ip]
	if !ok {
		return true
	}
	if now.After(w.until) {
		delete(l.entries, ip)
		return true
	}
	return w.count < 10
}

func (l *adminLimiter) recordFail(ip string, now time.Time) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.entries == nil {
		l.entries = map[string]adminFailWindow{}
	}
	w := l.entries[ip]
	if now.After(w.until) {
		w = adminFailWindow{until: now.Add(time.Minute)}
	}
	w.count++
	l.entries[ip] = w
}

func (l *adminLimiter) clear(ip string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.entries, ip)
}

func (g *gateway) admin(password string) http.Handler {
	limiter := &adminLimiter{}
	protected := http.NewCrossOriginProtection().Handler(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		link, notice, formErr := "", "", ""
		if r.Method == "POST" {
			r.Body = http.MaxBytesReader(w, r.Body, 4096)
			if err := r.ParseForm(); err != nil {
				http.Error(w, "invalid form", 400)
				return
			}
			action := r.PostForm.Get("action")
			var err error
			link, err = g.manage(r.PostForm)
			if err != nil {
				formErr = err.Error()
			} else if action == "cancel" {
				notice = "已取消指定邀请"
			} else if action == "clean_invites" {
				notice = "已清理过期邀请"
			} else if action == "update" {
				notice = "资料库配置已保存"
			} else if action == "revoke_device" {
				notice = "设备访问权限已撤销"
			} else if action == "unrevoke_device" {
				notice = "已解除设备撤销"
			} else if action == "delete_vault" {
				notice = "资料库及服务器密文已永久删除"
			} else if action == "reload_registry" {
				notice = "注册表已重新加载"
			}
		} else if r.Method != "GET" {
			http.Error(w, "method", 405)
			return
		}

		// 先在读锁内快照元数据和引用计数后的节点指针，再在锁外执行磁盘遍历。
		type vaultSnap struct {
			v    gatewayVault
			node *Node
			seen map[string]gatewayProfile
		}
		g.mu.RLock()
		registryFailed := g.registryFailed
		now := time.Now()
		invites := make([]adminInvite, 0, len(g.registry.Invites))
		validInvites, expiredInvites := 0, 0
		for id, t := range g.registry.Invites {
			expired := !t.Expires.After(now)
			if expired {
				expiredInvites++
			} else {
				validInvites++
			}
			invites = append(invites, adminInvite{
				ID:           id,
				Expires:      t.Expires,
				ExpiresLabel: t.Expires.UTC().Format("2006-01-02 15:04 UTC"),
				Expired:      expired,
			})
		}
		snaps := make([]vaultSnap, 0, len(g.registry.Vaults))
		for id, v := range g.registry.Vaults {
			n := g.nodes[id]
			if n != nil && !n.acquire() {
				n = nil
			}
			profCopy := make(map[string]gatewayProfile, len(v.Devices))
			for d := range v.Devices {
				if live, ok := g.seen[id+"/"+d]; ok {
					profCopy[d] = live
				} else if p, ok := v.Profiles[d]; ok {
					profCopy[d] = p
				}
			}
			snaps = append(snaps, vaultSnap{v: v, node: n, seen: profCopy})
		}
		regionLoaded := g.regions.v4 != nil || g.regions.v6 != nil
		g.mu.RUnlock()

		g.pairs.mu.Lock()
		g.pairs.prune(now)
		activePairs := len(g.pairs.boxes)
		g.pairs.mu.Unlock()

		sort.Slice(invites, func(i, j int) bool { return invites[i].Expires.Before(invites[j].Expires) })
		sort.Slice(snaps, func(i, j int) bool { return snaps[i].v.VaultID < snaps[j].v.VaultID })

		views := make([]adminVault, 0, len(snaps))
		var totalUsed int64
		totalActiveDevices := 0
		for _, snap := range snaps {
			var used int64
			if snap.node != nil {
				snap.node.mu.Lock()
				u, err := snap.node.usedBytes()
				snap.node.mu.Unlock()
				snap.node.release()
				if err != nil {
					http.Error(w, "storage unavailable", 500)
					return
				}
				used = u
			}
			totalUsed += used
			active, revoked := 0, 0
			devices := make([]adminDevice, 0, len(snap.v.Devices))
			for dev := range snap.v.Devices {
				isRevoked := snap.v.Revoked[dev]
				if isRevoked {
					revoked++
				} else {
					active++
				}
				p := snap.seen[dev]
				shortID := dev
				if len(shortID) > 8 {
					shortID = shortID[:8]
				}
				name := p.Name
				if name == "" {
					name = "设备 " + shortID
				}
				region := ""
				if addr, err := netip.ParseAddr(p.IP); err == nil {
					region = g.regions.lookup(addr)
				}
				seenLabel := "尚未上报"
				if !p.Seen.IsZero() {
					seenLabel = p.Seen.UTC().Format("2006-01-02 15:04 UTC")
				}
				devices = append(devices, adminDevice{
					VaultID:     snap.v.VaultID,
					DeviceID:    dev,
					ShortID:     shortID,
					DisplayName: name,
					IP:          p.IP,
					Region:      region,
					SeenLabel:   seenLabel,
					Revoked:     isRevoked,
				})
			}
			sort.Slice(devices, func(i, j int) bool { return devices[i].DeviceID < devices[j].DeviceID })
			totalActiveDevices += active
			quotaMiB := snap.v.QuotaBytes >> 20
			if quotaMiB < 1 {
				quotaMiB = 1
			}
			pct := 0
			if snap.v.QuotaBytes > 0 {
				pct = int(used * 100 / snap.v.QuotaBytes)
			}
			if pct > 100 {
				pct = 100
			}
			overQuota := used > snap.v.QuotaBytes
			barClass := ""
			if overQuota || pct >= 95 {
				barClass = "danger"
			} else if pct >= 85 {
				barClass = "warn"
			}
			shortVault := snap.v.VaultID
			if len(shortVault) > 8 {
				shortVault = shortVault[:8]
			}
			views = append(views, adminVault{
				ID:           snap.v.VaultID,
				ShortID:      shortVault,
				Members:      active,
				RevokedCount: revoked,
				Bytes:        used,
				Quota:        quotaMiB,
				UsedHuman:    formatBytesHuman(used),
				Percent:      pct,
				BarClass:     barClass,
				OverQuota:    overQuota,
				Paused:       snap.v.Paused,
				Devices:      devices,
			})
		}

		diskFreeHuman := "未知"
		if free, ok := gatewayFreeBytes(g.directory); ok {
			diskFreeHuman = formatBytesHuman(int64(free))
		}
		regionStatus := "仅显示 IP（未加载地区库）"
		if regionLoaded {
			regionStatus = "离线地区库已就绪"
		}
		var linkQR template.HTML
		if link != "" {
			linkQR = renderQRSVG(link, 150)
		}

		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if err := adminPage.Execute(w, map[string]any{
			"Origin":             g.origin,
			"RegistryFailed":     registryFailed,
			"Error":              formErr,
			"Notice":             notice,
			"Link":               link,
			"LinkQR":             linkQR,
			"Invites":            invites,
			"ValidInviteCount":   validInvites,
			"ExpiredInviteCount": expiredInvites,
			"Vaults":             views,
			"TotalActiveDevices": totalActiveDevices,
			"TotalUsedHuman":     formatBytesHuman(totalUsed),
			"ActivePairBoxes":    activePairs,
			"DiskFreeHuman":      diskFreeHuman,
			"RegionDBStatus":     regionStatus,
		}); err != nil {
			_ = fmt.Sprintf("render admin page: %v", err)
		}
	}))
	want := sha256.Sum256([]byte(password))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Frame-Options", "DENY")
		// HTTP form POSTs need their Origin preserved for cross-origin checks.
		w.Header().Set("Referrer-Policy", "same-origin")
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		clientIP := r.RemoteAddr
		if addr := clientAddr(r); addr.IsValid() {
			clientIP = addr.String()
		}
		now := time.Now()
		if !limiter.allow(clientIP, now) {
			http.Error(w, "too many attempts", http.StatusTooManyRequests)
			return
		}
		user, pass, ok := r.BasicAuth()
		got := sha256.Sum256([]byte(pass))
		if !ok || user != "admin" || subtle.ConstantTimeCompare(got[:], want[:]) != 1 {
			if ok {
				limiter.recordFail(clientIP, now)
			}
			w.Header().Set("WWW-Authenticate", `Basic realm="SeqPoint"`)
			http.Error(w, "login required", 401)
			return
		}
		limiter.clear(clientIP)
		protected.ServeHTTP(w, r)
	})
}
