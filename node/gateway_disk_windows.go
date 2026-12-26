//go:build windows

package main

import (
	"syscall"
	"unsafe"
)

var (
	kernel32               = syscall.NewLazyDLL("kernel32.dll")
	procGetDiskFreeSpaceEx = kernel32.NewProc("GetDiskFreeSpaceExW")
)

func gatewayFreeBytes(path string) (uint64, bool) {
	ptr, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		return 0, false
	}
	var freeAvailable uint64
	r1, _, _ := procGetDiskFreeSpaceEx.Call(
		uintptr(unsafe.Pointer(ptr)),
		uintptr(unsafe.Pointer(&freeAvailable)),
		0,
		0,
	)
	if r1 == 0 {
		return 0, false
	}
	return freeAvailable, true
}

func gatewayHasRoom(path string) bool {
	free, ok := gatewayFreeBytes(path)
	if !ok {
		return false
	}
	// 预留 256 MiB 缓冲并覆盖 16 个并发上传峰值。
	return free > 256<<20+16*maxFile
}
