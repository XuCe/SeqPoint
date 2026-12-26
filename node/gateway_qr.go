package main

import (
	"fmt"
	"html/template"
	"math/bits"
	"strings"
)

// qrVersionSpec 定义 ISO/IEC 18004 Byte 模式纠错等级 L（Versions 1..12）的块容量参数。
type qrVersionSpec struct {
	version    int
	size       int
	dataBytes  int
	ecPerBlock int
	group1Cnt  int
	group1Data int
	group2Cnt  int
	group2Data int
	alignPos   []int
}

var qrVersionsL = []qrVersionSpec{
	{1, 21, 19, 7, 1, 19, 0, 0, nil},
	{2, 25, 34, 10, 1, 34, 0, 0, []int{6, 18}},
	{3, 29, 55, 15, 1, 55, 0, 0, []int{6, 22}},
	{4, 33, 80, 20, 1, 80, 0, 0, []int{6, 26}},
	{5, 37, 108, 26, 1, 108, 0, 0, []int{6, 30}},
	{6, 41, 136, 18, 2, 68, 0, 0, []int{6, 34}},
	{7, 45, 156, 20, 2, 78, 0, 0, []int{6, 22, 38}},
	{8, 49, 194, 24, 2, 97, 0, 0, []int{6, 24, 42}},
	{9, 53, 232, 30, 2, 116, 0, 0, []int{6, 26, 46}},
	{10, 57, 274, 18, 2, 68, 2, 69, []int{6, 28, 50}},
	{11, 61, 324, 20, 4, 81, 0, 0, []int{6, 30, 54}},
	{12, 65, 370, 24, 2, 92, 2, 93, []int{6, 32, 58}},
}

// qrGFExp / qrGFLog 为 GF(256)（本原多项式 0x11D）的对数指数表，用于 Reed-Solomon 纠错。
var (
	qrGFExp [512]byte
	qrGFLog [256]byte
)

func init() {
	x := 1
	for i := 0; i < 255; i++ {
		qrGFExp[i] = byte(x)
		qrGFLog[x] = byte(i)
		x <<= 1
		if x >= 256 {
			x ^= 0x11D
		}
	}
	for i := 255; i < 512; i++ {
		qrGFExp[i] = qrGFExp[i-255]
	}
}

func qrGFMul(a, b byte) byte {
	if a == 0 || b == 0 {
		return 0
	}
	return qrGFExp[int(qrGFLog[a])+int(qrGFLog[b])]
}

func qrRSRemainder(data []byte, ecLen int) []byte {
	gen := make([]byte, ecLen+1)
	gen[0] = 1
	for i := 0; i < ecLen; i++ {
		root := qrGFExp[i]
		for j := i + 1; j >= 1; j-- {
			gen[j] = gen[j-1] ^ qrGFMul(gen[j], root)
		}
		gen[0] = qrGFMul(gen[0], root)
	}
	// gen 为低次到高次排列，转换为高次到低次用于长除法。
	for i, j := 0, len(gen)-1; i < j; i, j = i+1, j-1 {
		gen[i], gen[j] = gen[j], gen[i]
	}
	rem := make([]byte, ecLen)
	for _, b := range data {
		factor := b ^ rem[0]
		copy(rem, rem[1:])
		rem[ecLen-1] = 0
		if factor != 0 {
			for i := 0; i < ecLen; i++ {
				rem[i] ^= qrGFMul(gen[i+1], factor)
			}
		}
	}
	return rem
}

type qrBitBuf struct {
	bits []bool
}

func (b *qrBitBuf) appendBits(val uint32, length int) {
	for i := length - 1; i >= 0; i-- {
		b.bits = append(b.bits, ((val>>i)&1) != 0)
	}
}

func (b *qrBitBuf) bytes() []byte {
	n := (len(b.bits) + 7) / 8
	out := make([]byte, n)
	for i, bit := range b.bits {
		if bit {
			out[i/8] |= 1 << (7 - (i % 8))
		}
	}
	return out
}

func selectQRVersion(byteLen int) (qrVersionSpec, bool) {
	for _, spec := range qrVersionsL {
		countBits := 8
		if spec.version >= 10 {
			countBits = 16
		}
		maxData := (spec.dataBytes*8 - 4 - countBits) / 8
		if byteLen <= maxData {
			return spec, true
		}
	}
	return qrVersionSpec{}, false
}

func encodeQRMatrix(text string) ([][]bool, bool) {
	raw := []byte(text)
	spec, ok := selectQRVersion(len(raw))
	if !ok {
		return nil, false
	}
	countBits := 8
	if spec.version >= 10 {
		countBits = 16
	}
	buf := &qrBitBuf{}
	buf.appendBits(0b0100, 4) // Byte 模式
	buf.appendBits(uint32(len(raw)), countBits)
	for _, by := range raw {
		buf.appendBits(uint32(by), 8)
	}
	totalBits := spec.dataBytes * 8
	term := min(4, totalBits-len(buf.bits))
	buf.appendBits(0, term)
	if mod := len(buf.bits) % 8; mod != 0 {
		buf.appendBits(0, 8-mod)
	}
	codewords := buf.bytes()
	padBytes := [2]byte{0xEC, 0x11}
	for i := 0; len(codewords) < spec.dataBytes; i++ {
		codewords = append(codewords, padBytes[i%2])
	}

	// 拆块并计算各块 RS 纠错字节。
	numBlocks := spec.group1Cnt + spec.group2Cnt
	dataBlocks := make([][]byte, 0, numBlocks)
	ecBlocks := make([][]byte, 0, numBlocks)
	offset := 0
	for i := 0; i < spec.group1Cnt; i++ {
		blk := codewords[offset : offset+spec.group1Data]
		dataBlocks = append(dataBlocks, blk)
		ecBlocks = append(ecBlocks, qrRSRemainder(blk, spec.ecPerBlock))
		offset += spec.group1Data
	}
	for i := 0; i < spec.group2Cnt; i++ {
		blk := codewords[offset : offset+spec.group2Data]
		dataBlocks = append(dataBlocks, blk)
		ecBlocks = append(ecBlocks, qrRSRemainder(blk, spec.ecPerBlock))
		offset += spec.group2Data
	}

	maxDataLen := spec.group1Data
	if spec.group2Cnt > 0 && spec.group2Data > maxDataLen {
		maxDataLen = spec.group2Data
	}
	stream := make([]byte, 0, spec.dataBytes+numBlocks*spec.ecPerBlock)
	for i := 0; i < maxDataLen; i++ {
		for _, blk := range dataBlocks {
			if i < len(blk) {
				stream = append(stream, blk[i])
			}
		}
	}
	for i := 0; i < spec.ecPerBlock; i++ {
		for _, blk := range ecBlocks {
			stream = append(stream, blk[i])
		}
	}

	size := spec.size
	modules := make([][]bool, size)
	isFunc := make([][]bool, size)
	for y := 0; y < size; y++ {
		modules[y] = make([]bool, size)
		isFunc[y] = make([]bool, size)
	}
	setFunc := func(x, y int, dark bool) {
		if x < 0 || y < 0 || x >= size || y >= size {
			return
		}
		modules[y][x] = dark
		isFunc[y][x] = true
	}

	// 绘制 3 个定位图案与隔离白边。
	drawFinder := func(cx, cy int) {
		for dy := -4; dy <= 4; dy++ {
			for dx := -4; dx <= 4; dx++ {
				dist := max(absInt(dx), absInt(dy))
				setFunc(cx+dx, cy+dy, dist != 2 && dist != 4)
			}
		}
	}
	drawFinder(3, 3)
	drawFinder(size-4, 3)
	drawFinder(3, size-4)

	// 定位定时线。
	for i := 0; i < size; i++ {
		if !isFunc[6][i] {
			setFunc(i, 6, i%2 == 0)
		}
		if !isFunc[i][6] {
			setFunc(6, i, i%2 == 0)
		}
	}

	// 对齐图案（避开定位图案区域）。
	for _, ay := range spec.alignPos {
		for _, ax := range spec.alignPos {
			if isFunc[ay][ax] {
				continue
			}
			for dy := -2; dy <= 2; dy++ {
				for dx := -2; dx <= 2; dx++ {
					dist := max(absInt(dx), absInt(dy))
					setFunc(ax+dx, ay+dy, dist != 1)
				}
			}
		}
	}

	// 预留格式信息区与固定暗模块。
	for i := 0; i < 9; i++ {
		if i != 6 {
			setFunc(8, i, false)
			setFunc(i, 8, false)
		}
	}
	for i := 0; i < 8; i++ {
		setFunc(size-1-i, 8, false)
		setFunc(8, size-1-i, false)
	}
	setFunc(8, size-8, true)

	// Version >= 7 写入 18 位版本信息。
	if spec.version >= 7 {
		rem := spec.version
		for i := 0; i < 12; i++ {
			rem = (rem << 1) ^ (((rem >> 11) & 1) * 0x1F25)
		}
		verBits := (spec.version << 12) | rem
		for i := 0; i < 18; i++ {
			bit := ((verBits >> i) & 1) != 0
			a := size - 11 + i%3
			b := i / 3
			setFunc(a, b, bit)
			setFunc(b, a, bit)
		}
	}

	// 按之字形顺序填充数据与纠错比特。
	bitIdx := 0
	totalStreamBits := len(stream) * 8
	for right := size - 1; right >= 1; right -= 2 {
		if right == 6 {
			right = 5
		}
		for vert := 0; vert < size; vert++ {
			for j := 0; j < 2; j++ {
				x := right - j
				upward := ((right + 1) & 2) == 0
				y := vert
				if upward {
					y = size - 1 - vert
				}
				if isFunc[y][x] {
					continue
				}
				dark := false
				if bitIdx < totalStreamBits {
					dark = ((stream[bitIdx/8] >> (7 - (bitIdx % 8))) & 1) != 0
					bitIdx++
				}
				modules[y][x] = dark
			}
		}
	}

	// 选择惩罚分最低的掩码（0..7），提升扫码识别率。
	bestMask := 0
	bestPenalty := int(^uint(0) >> 1)
	var best [][]bool
	for mask := 0; mask < 8; mask++ {
		cand := applyQRMask(modules, isFunc, mask)
		writeQRFormatBits(cand, mask)
		if p := qrPenalty(cand); p < bestPenalty {
			bestPenalty = p
			bestMask = mask
			best = cand
		}
	}
	_ = bestMask
	return best, true
}

func applyQRMask(modules, isFunc [][]bool, mask int) [][]bool {
	size := len(modules)
	out := make([][]bool, size)
	for y := 0; y < size; y++ {
		out[y] = make([]bool, size)
		for x := 0; x < size; x++ {
			dark := modules[y][x]
			if !isFunc[y][x] && qrMaskCond(mask, x, y) {
				dark = !dark
			}
			out[y][x] = dark
		}
	}
	return out
}

func qrMaskCond(mask, x, y int) bool {
	switch mask {
	case 0:
		return (x+y)%2 == 0
	case 1:
		return y%2 == 0
	case 2:
		return x%3 == 0
	case 3:
		return (x+y)%3 == 0
	case 4:
		return (y/2+x/3)%2 == 0
	case 5:
		return (x*y)%2+(x*y)%3 == 0
	case 6:
		return ((x*y)%2+(x*y)%3)%2 == 0
	default:
		return ((x+y)%2+(x*y)%3)%2 == 0
	}
}

func writeQRFormatBits(modules [][]bool, mask int) {
	size := len(modules)
	// 纠错等级 L 的格式指示位为 01。
	data := (0b01 << 3) | mask
	rem := data
	for i := 0; i < 10; i++ {
		rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537)
	}
	formatBits := ((data << 10) | rem) ^ 0x5412
	for i := 0; i <= 5; i++ {
		modules[i][8] = ((formatBits >> i) & 1) != 0
	}
	modules[7][8] = ((formatBits >> 6) & 1) != 0
	modules[8][8] = ((formatBits >> 7) & 1) != 0
	modules[8][7] = ((formatBits >> 8) & 1) != 0
	for i := 9; i < 15; i++ {
		modules[8][14-i] = ((formatBits >> i) & 1) != 0
	}
	for i := 0; i < 8; i++ {
		modules[8][size-1-i] = ((formatBits >> i) & 1) != 0
	}
	for i := 8; i < 15; i++ {
		modules[size-15+i][8] = ((formatBits >> i) & 1) != 0
	}
	modules[size-8][8] = true
}

func qrPenalty(m [][]bool) int {
	size := len(m)
	penalty := 0
	// 规则 1：同色连续块
	for y := 0; y < size; y++ {
		run := 1
		for x := 1; x < size; x++ {
			if m[y][x] == m[y][x-1] {
				run++
				if run == 5 {
					penalty += 3
				} else if run > 5 {
					penalty++
				}
			} else {
				run = 1
			}
		}
	}
	for x := 0; x < size; x++ {
		run := 1
		for y := 1; y < size; y++ {
			if m[y][x] == m[y-1][x] {
				run++
				if run == 5 {
					penalty += 3
				} else if run > 5 {
					penalty++
				}
			} else {
				run = 1
			}
		}
	}
	// 规则 2：2x2 同色方块
	for y := 0; y < size-1; y++ {
		for x := 0; x < size-1; x++ {
			c := m[y][x]
			if c == m[y][x+1] && c == m[y+1][x] && c == m[y+1][x+1] {
				penalty += 3
			}
		}
	}
	// 规则 4：暗模块比例偏移
	dark := 0
	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			if m[y][x] {
				dark++
			}
		}
	}
	total := size * size
	k := (absInt(dark*20-total*10) + total - 1) / total
	if k > 0 {
		penalty += (k - 1) * 10
	}
	_ = bits.OnesCount(0)
	return penalty
}

func absInt(v int) int {
	if v < 0 {
		return -v
	}
	return v
}

// renderQRSVG 使用暖白底与胡桃深墨输出零外部依赖的矢量 SVG 二维码。
func renderQRSVG(text string, size int) template.HTML {
	matrix, ok := encodeQRMatrix(text)
	if !ok {
		return ""
	}
	const quiet = 3
	dim := len(matrix) + quiet*2
	var b strings.Builder
	b.Grow(len(matrix) * len(matrix) * 8)
	fmt.Fprintf(&b, `<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" role="img" aria-label="邀请二维码" shape-rendering="crispEdges">`, size, size, dim, dim)
	fmt.Fprintf(&b, `<rect width="%d" height="%d" fill="#FFFDF9"/>`, dim, dim)
	b.WriteString(`<path fill="#221E17" d="`)
	for y, row := range matrix {
		for x, dark := range row {
			if dark {
				fmt.Fprintf(&b, "M%d,%dh1v1h-1z", x+quiet, y+quiet)
			}
		}
	}
	b.WriteString(`"/></svg>`)
	return template.HTML(b.String())
}
