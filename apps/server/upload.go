package main

import (
	"bufio"
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net/http"
	"os"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

// A json.Decoder on the entire envelope would allocate the largest string.
// Decode only bounded metadata, returning lookahead to the stream.
type envelope struct{ *bufio.Reader }

var invalid = errors.New("invalid upload")
var tooLarge = errors.New("attachment too large")

func (b *envelope) next() (byte, error) {
	for {
		c, e := b.ReadByte()
		if e != nil || !bytes.ContainsRune([]byte(" \t\r\n"), rune(c)) {
			return c, e
		}
	}
}

func (b *envelope) small(v any) error {
	d := json.NewDecoder(io.LimitReader(b.Reader, 8192))
	if e := d.Decode(v); e != nil {
		return e
	}
	b.Reader = bufio.NewReader(io.MultiReader(d.Buffered(), b.Reader))
	return nil
}

func (b *envelope) object(field func(string) error) error {
	c, e := b.next()
	if e != nil || c != '{' {
		return invalid
	}
	seen := map[string]bool{}
	for {
		var key string
		if len(seen) >= 16 || b.small(&key) != nil || seen[key] {
			return invalid
		}
		seen[key] = true
		c, e = b.next()
		if e != nil || c != ':' {
			return invalid
		}
		if e = field(key); e != nil {
			return e
		}
		c, e = b.next()
		if e != nil {
			return invalid
		}
		if c == '}' {
			return nil
		}
		if c != ',' {
			return invalid
		}
	}
}

// The only JSON escape routinely emitted by Apple's Base64 encoder is slash.
// Also accept Unicode escapes for ASCII Base64 characters.
type encodedString struct {
	b    *envelope
	done bool
}

func (r *encodedString) Read(p []byte) (int, error) {
	if r.done {
		return 0, io.EOF
	}
	for i := range p {
		c, e := r.b.ReadByte()
		if e != nil {
			return i, io.ErrUnexpectedEOF
		}
		if c == '"' {
			r.done = true
			return i, io.EOF
		}
		if c == '\\' {
			c, e = r.b.ReadByte()
			if e != nil {
				return i, invalid
			}
			if c == 'u' {
				var esc = [8]byte{'"', '\\', 'u', 0, 0, 0, 0, '"'}
				var s string
				if _, e = io.ReadFull(r.b, esc[3:7]); e != nil || json.Unmarshal(esc[:], &s) != nil || len(s) != 1 {
					return i, invalid
				}
				c = s[0]
			} else if c != '/' {
				return i, invalid
			}
		}
		if c < 32 {
			return i, invalid
		}
		p[i] = c
	}
	return len(p), nil
}

func (b *envelope) attachment(root *os.Root, name string, limit int64) (string, error) {
	if c, e := b.next(); e != nil || c != '"' {
		return "", invalid
	}
	f, e := root.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if e != nil {
		return "", e
	}
	h := sha256.New()
	raw := &encodedString{b: b}
	dec := base64.NewDecoder(base64.StdEncoding, raw)
	n, e := io.Copy(io.MultiWriter(f, h), io.LimitReader(dec, limit+1))
	closeErr := f.Close()
	if n > limit {
		return "", tooLarge
	}
	if e != nil || closeErr != nil || !raw.done || n == 0 {
		return "", invalid
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func parse(reader io.Reader, stage *os.Root) (message, map[string]string, error) {
	var m message
	files := map[string]string{}
	b := &envelope{bufio.NewReader(reader)}
	err := b.object(func(key string) error {
		switch key {
		case "message":
			return b.small(&m)
		case "attachments":
			return b.object(func(name string) error {
				if !part(name) {
					return invalid
				}
				limit := int64(48 * MiB)
				if name == "note.txt" {
					limit = MiB
				}
				hash, e := b.attachment(stage, name, limit)
				files[name] = hash
				return e
			})
		}
		var extra json.RawMessage
		return b.small(&extra)
	})
	if err == nil {
		if _, e := b.next(); e != io.EOF {
			err = invalid
		}
	}
	return m, files, err
}

func validPart(stage *os.Root, name string, i image) bool {
	f, e := stage.Open(name)
	if e != nil {
		return false
	}
	defer f.Close()
	switch name {
	case "ink.png":
		return validPNG(f, i)
	case "voice.m4a":
		var buf [13]byte
		_, e := io.ReadFull(f, buf[:])
		return e == nil && string(buf[4:8]) == "ftyp"
	case "note.txt":
		r := bufio.NewReader(f)
		text := false
		for {
			v, n, e := r.ReadRune()
			if e == io.EOF {
				return text
			}
			if e != nil || v == utf8.RuneError && n == 1 {
				return false
			}
			if !unicode.IsSpace(v) {
				text = true
			}
		}
	}
	return false
}

func (s *service) upload(w http.ResponseWriter, r *http.Request, p post) int {
	if strings.Split(r.Header.Get("Content-Type"), ";")[0] != "application/json" {
		return 415
	}
	const maxBody = 130 * MiB
	if r.ContentLength > maxBody {
		return 413
	}
	select {
	case s.uploads <- struct{}{}:
		defer func() { <-s.uploads }()
	case <-r.Context().Done():
		return 408
	}
	// Stage outside messages so invalid uploads leave no visible receipt.
	tmp := fmt.Sprintf("%s/.upload-%s", p.folder(), rand.Text())
	if s.root.Mkdir(tmp, 0700) != nil {
		return 500
	}
	defer s.root.RemoveAll(tmp)
	stage, e := s.root.OpenRoot(tmp)
	if e != nil {
		return 500
	}
	defer stage.Close()
	m, hashes, e := parse(http.MaxBytesReader(w, r.Body, maxBody), stage)
	var limit *http.MaxBytesError
	if errors.Is(e, tooLarge) || errors.As(e, &limit) {
		return 413
	}
	if e != nil || m.Schema != 1 || !uuidRE.MatchString(m.ID) || len(hashes) == 0 || !maps.Equal(hashes, m.Files) {
		return 400
	}
	if _, err := time.Parse("2006-01-02T15:04:05.000Z", m.Created); err != nil {
		return 400
	}
	i, ok := p.screen(m.Screen)
	if !ok || m.Token != p.Token {
		return 409
	}
	if part := m.Map; part != nil {
		if !uuidRE.MatchString(part.ID) || part.Part < 0 || part.Part >= part.Total || hashes["ink.png"] == "" || hashes["note.txt"] == "" {
			return 400
		}
		if part.Part == part.Total-1 {
			if part.Kind != "overview" {
				return 400
			}
			// The overview is canvas-shaped. The PNG reader still enforces its pixel limit.
			i.Width, i.Height = 0, 0
		} else if part.Kind != "crop" {
			return 400
		}
	}
	for k, d := range hashes {
		if k == "ink.png" && d == i.Hash || !validPart(stage, k, i) {
			return 400
		}
	}
	data, e := json.Marshal(m)
	if e != nil || len(data) > 8192 {
		return 400
	}
	if stage.WriteFile("message.json", data, 0600) != nil {
		return 500
	}
	// Recheck the target after the potentially long upload.
	current, _, status := s.readPost(p.Session, p.Round)
	if status != 200 || current.Token != p.Token {
		return 409
	}
	orig, status := s.verified(p.folder()+"/"+i.Name, i.Hash)
	if status != 200 {
		return status
	}
	orig.Close()
	saved, status := s.commit(p, tmp, m)
	if status < 400 {
		w.WriteHeader(status)
		json.NewEncoder(w).Encode(saved)
	}
	return status
}

func (s *service) commit(p post, tmp string, m message) (message, int) {
	s.publish.Lock()
	defer s.publish.Unlock()
	base := p.folder() + "/messages"
	if e := s.root.Mkdir(base, 0700); e != nil && !os.IsExist(e) {
		return m, 500
	}
	if !s.dir(base) {
		return m, 404
	}
	target := base + "/" + m.ID
	if _, e := s.root.Lstat(target); !os.IsNotExist(e) {
		old, status := s.receipt(p, m.ID)
		if status != 200 || old.Screen != m.Screen || (old.Map == nil) != (m.Map == nil) || (old.Map != nil && *old.Map != *m.Map) || !maps.Equal(old.Files, m.Files) {
			return m, 409
		}
		for k, d := range m.Files {
			f, status := s.verified(target+"/"+k, d)
			if status != 200 {
				return m, 409
			}
			f.Close()
		}
		return old, 200
	}
	if s.root.Rename(tmp, target) != nil {
		return m, 500
	}
	return m, 201
}
