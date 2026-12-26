//go:build windows

package main

import "os"

// Windows 不支持对只读目录句柄执行 FlushFileBuffers，调用会返回 Access is denied。
func syncDirPath(*os.Root, string) error {
	return nil
}

func syncOSDir(string) error {
	return nil
}
