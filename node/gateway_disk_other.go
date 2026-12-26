//go:build !linux && !darwin && !windows

package main

func gatewayFreeBytes(string) (uint64, bool) { return 0, false }

func gatewayHasRoom(string) bool { return false }
