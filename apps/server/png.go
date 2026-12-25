package main

import (
	"bufio"
	"compress/zlib"
	"encoding/binary"
	"hash/crc32"
	"image/png"
	"io"
	"os"
)

// Inspect the PNG header and CRCs without allocating a full RGBA canvas.
// Feed IDAT bytes through a pipe to validate each scanline (including Adam7).
func validPNG(f *os.File, i image) bool {
	cfg, e := png.DecodeConfig(f)
	if i.Width == 0 && i.Height == 0 {
		i.Width, i.Height = cfg.Width, cfg.Height
	}
	if e != nil || cfg.Width != i.Width || cfg.Height != i.Height || i.Width <= 0 || i.Height <= 0 || i.Width > 24000000/i.Height {
		return false
	}
	if _, e = f.Seek(8, 0); e != nil {
		return false
	}
	reader, writer := io.Pipe()
	defer writer.Close()
	result := make(chan bool, 1)
	go func() { defer reader.Close(); result <- scanlines(reader, i) }()
	var header [8]byte
	var crc [4]byte
	buf := make([]byte, 32768)
	source := bufio.NewReader(f)
	digest := crc32.NewIEEE()
	started, finished := false, false
	for {
		if _, e = io.ReadFull(source, header[:]); e != nil {
			return false
		}
		size := int64(binary.BigEndian.Uint32(header[:4]))
		kind := string(header[4:])
		digest.Reset()
		digest.Write(header[4:])
		var dst io.Writer = digest
		switch kind {
		case "IHDR":
			if started || size != 13 {
				return false
			}
			started = true
			dst = io.MultiWriter(digest, writer)
		case "IDAT":
			if !started || finished {
				return false
			}
			dst = io.MultiWriter(digest, writer)
		case "IEND":
			if size != 0 {
				return false
			}
			finished = true
		default:
			if header[4]&32 == 0 && kind != "PLTE" {
				return false
			}
		}
		n, e := io.CopyBuffer(dst, io.LimitReader(source, size), buf)
		if e != nil || n != size {
			return false
		}
		if _, e = io.ReadFull(source, crc[:]); e != nil || binary.BigEndian.Uint32(crc[:]) != digest.Sum32() {
			return false
		}
		if finished {
			writer.Close()
			return <-result
		}
	}
}

func scanlines(r io.Reader, i image) bool {
	var h [13]byte
	if _, e := io.ReadFull(r, h[:]); e != nil {
		return false
	}
	channels := map[byte]int{0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[h[9]]
	bits := int(h[8]) * channels
	if bits == 0 {
		return false
	}
	passes := [][4]int{{0, 0, 1, 1}}
	if h[12] == 1 {
		passes = [][4]int{{0, 0, 8, 8}, {4, 0, 8, 8}, {0, 4, 4, 8}, {2, 0, 4, 4}, {0, 2, 2, 4}, {1, 0, 2, 2}, {0, 1, 1, 2}}
	}
	compressed := bufio.NewReader(r)
	stream, e := zlib.NewReader(compressed)
	if e != nil {
		return false
	}
	defer stream.Close()
	data := bufio.NewReaderSize(stream, 32768)
	for _, p := range passes {
		width := (i.Width - p[0] + p[2] - 1) / p[2]
		if width <= 0 {
			continue
		}
		for y := p[1]; y < i.Height; y += p[3] {
			filter, e := data.ReadByte()
			if e != nil || filter > 4 {
				return false
			}
			if _, e = data.Discard((width*bits + 7) / 8); e != nil {
				return false
			}
		}
	}
	if _, e = data.ReadByte(); e != io.EOF {
		return false
	}
	_, e = compressed.ReadByte()
	return e == io.EOF
}
