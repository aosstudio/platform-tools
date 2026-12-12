// SPDX-License-Identifier: Apache-2.0

package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

func runTool(name string, args ...string) error {
	command := exec.Command(name, args...)
	command.Stdin, command.Stdout, command.Stderr = os.Stdin, os.Stdout, os.Stderr
	return command.Run()
}

func formatSparse(formatter string, arguments []string) error {
	var options, operands []string
	var size string
	sparse, extraDevice := false, false
	for len(arguments) > 0 {
		token := arguments[0]
		arguments = arguments[1:]
		switch {
		case token == "--":
			operands = append(operands, arguments...)
			arguments = nil
			continue
		case strings.HasPrefix(token, "--"):
			return errRaw
		case len(token) < 2 || token[0] != '-':
			operands = append(operands, token)
			continue
		}
		for flags := token[1:]; flags != ""; flags = flags[1:] {
			flag := flags[0]
			option := "-" + string(flag)
			if strings.ContainsRune("qhHimrVf", rune(flag)) {
				options = append(options, option)
				continue
			}
			if !strings.ContainsRune("abcCdeEgloORsSztTUwZ", rune(flag)) {
				return errRaw
			}
			value := flags[1:]
			if value == "" {
				if len(arguments) == 0 {
					return errRaw
				}
				value, arguments = arguments[0], arguments[1:]
			}
			if flag == 'S' {
				sparse, size = true, value
			} else {
				extraDevice = extraDevice || flag == 'c'
				options = append(options, option, value)
			}
			break
		}
	}
	if !sparse {
		return errRaw
	}
	length, err := strconv.ParseUint(size, 10, 63)
	if err != nil || len(operands) != 1 || extraDevice {
		return errors.New("sparse F2FS formatting requires a size in bytes and one output file")
	}
	output := operands[0]
	if info, err := os.Stat(output); err == nil && !info.Mode().IsRegular() {
		return errors.New("sparse F2FS output must be a regular file")
	} else if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	work, err := os.MkdirTemp(filepath.Dir(output), ".f2fs.")
	if err != nil {
		return err
	}
	defer os.RemoveAll(work)
	raw, err := os.Create(filepath.Join(work, "raw.img"))
	if err != nil {
		return err
	}
	err = errors.Join(raw.Truncate(int64(length)), raw.Close())
	if err != nil {
		return err
	}
	if err := runTool(formatter, append(options, "-t", "0", raw.Name())...); err != nil {
		return err
	}
	sparseImage := filepath.Join(work, "sparse.img")
	if err := runTool(filepath.Join(filepath.Dir(formatter), "img2simg.exe"), raw.Name(), sparseImage); err != nil {
		return err
	}
	source, err := os.Open(sparseImage)
	if err != nil {
		return err
	}
	defer source.Close()
	destination, err := os.OpenFile(output, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0666)
	if err != nil {
		return err
	}
	_, err = io.Copy(destination, source)
	return errors.Join(err, destination.Close())
}

var errRaw = errors.New("raw F2FS formatting")

func main() {
	executable, err := os.Executable()
	if err == nil {
		formatter := filepath.Join(filepath.Dir(executable), "libexec", filepath.Base(executable))
		err = formatSparse(formatter, os.Args[1:])
		if errors.Is(err, errRaw) {
			err = runTool(formatter, os.Args[1:]...)
		}
	}
	if err != nil {
		var child *exec.ExitError
		if errors.As(err, &child) {
			os.Exit(child.ExitCode())
		}
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
