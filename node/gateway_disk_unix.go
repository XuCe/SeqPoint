//go:build linux || darwin

package main

import "syscall"

func gatewayFreeBytes(path string) (uint64, bool) {
	var st syscall.Statfs_t
	if err := syscall.Statfs(path, &st); err != nil {
		return 0, false
	}
	return uint64(st.Bavail) * uint64(st.Bsize), true
}

func gatewayHasRoom(path string) bool {
	free, ok := gatewayFreeBytes(path)
	if !ok {
		return false
	}
	// Keep 256 MiB free even with all sixteen bounded uploads in flight.
	return free > 256<<20+16*maxFile
}
