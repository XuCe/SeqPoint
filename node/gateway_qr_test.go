package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestEncodeQRMatrixAndSVG(t *testing.T) {
	url := "http://gateway.test:8385/invite#gw." + strings.Repeat("a1", 32)
	matrix, ok := encodeQRMatrix(url)
	if !ok {
		t.Fatal("expected valid QR matrix for gateway invite URL")
	}
	size := len(matrix)
	if size < 21 || (size-17)%4 != 0 {
		t.Fatalf("unexpected QR dimension: %d", size)
	}
	// 验证三个角落的 7x7 定位图案核心为暗色且边框符合规范。
	corners := [][2]int{{0, 0}, {size - 7, 0}, {0, size - 7}}
	for _, c := range corners {
		ox, oy := c[0], c[1]
		if !matrix[oy][ox] || !matrix[oy+3][ox+3] || !matrix[oy+6][ox+6] {
			t.Fatalf("finder pattern broken at (%d,%d)", ox, oy)
		}
		if matrix[oy+1][ox+1] || matrix[oy+1][ox+5] || matrix[oy+5][ox+1] {
			t.Fatalf("finder inner white ring broken at (%d,%d)", ox, oy)
		}
	}
	svg := string(renderQRSVG(url, 180))
	if !strings.HasPrefix(svg, "<svg ") || !strings.HasSuffix(svg, "</svg>") || !strings.Contains(svg, "#221E17") {
		t.Fatalf("unexpected SVG output: %.80s", svg)
	}
	// 超长输入应安全返回空串而非 panic。
	if tooLong := renderQRSVG(strings.Repeat("x", 600), 180); tooLong != "" {
		t.Fatal("expected empty SVG for oversized input")
	}
	if _, ok := encodeQRMatrix(fmt.Sprintf("http://192.168.2.191:8385/join#%s", strings.Repeat("K", 43))); !ok {
		t.Fatal("expected valid QR matrix for join link")
	}
}
