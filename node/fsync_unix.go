//go:build !windows

package main

import (
	"errors"
	"os"
)

func syncDirPath(root *os.Root, rel string) error {
	directory, err := root.Open(rel)
	if err != nil {
		return err
	}
	return errors.Join(directory.Sync(), directory.Close())
}

func syncOSDir(path string) error {
	directory, err := os.Open(path)
	if err != nil {
		return err
	}
	return errors.Join(directory.Sync(), directory.Close())
}
