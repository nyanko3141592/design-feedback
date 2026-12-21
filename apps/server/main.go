// The exchange folder is the database. There is no background scanner.
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
)

const MiB = 1 << 20

var (
	sessionRE = regexp.MustCompile("^[a-z0-9][a-z0-9_-]{0,79}-[a-f0-9]{12}$")
	roundRE   = regexp.MustCompile("^r[0-9]{3,}$")
	uuidRE    = regexp.MustCompile("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")
	imageRE   = regexp.MustCompile("^[1-9][0-9]*[a-z]?-[a-z0-9][a-z0-9_-]*[.]png$")
)

func part(s string) bool { return s == "ink.png" || s == "note.txt" || s == "voice.m4a" }

type image struct {
	ID, Name, Hash string
	Width, Height  int
}

type post struct {
	Schema                         int
	Session, Round, Token, Created string
	Project                        struct{ ID string }
	Images                         []image
}

type message struct {
	Schema  int               `json:"schema"`
	ID      string            `json:"id"`
	Screen  string            `json:"screen"`
	Token   string            `json:"token"`
	Created string            `json:"created"`
	Files   map[string]string `json:"files"`
}

type entry struct {
	Post     json.RawMessage `json:"post"`
	Messages []message       `json:"messages"`
	Skipped  int             `json:"skipped"`
	created  string
}

type service struct {
	root     *os.Root
	publish  sync.Mutex
	uploads  chan struct{}
	requests *log.Logger
}

func (s *service) dir(name string) bool {
	st, e := s.root.Lstat(name)
	return e == nil && st.IsDir()
}

func (s *service) regular(name string) bool {
	st, e := s.root.Lstat(name)
	return e == nil && st.Mode().IsRegular()
}

func (s *service) open(name string, limit int64) (*os.File, error) {
	st, e := s.root.Lstat(name)
	if e != nil || !st.Mode().IsRegular() || st.Size() > limit || st.Sys().(*syscall.Stat_t).Nlink != 1 {
		return nil, os.ErrInvalid
	}
	f, e := s.root.Open(name)
	if e != nil {
		return nil, e
	}
	actual, e := f.Stat()
	if e != nil || !os.SameFile(actual, st) {
		f.Close()
		return nil, os.ErrInvalid
	}
	return f, nil
}

func (s *service) metadata(name string, limit int64) ([]byte, error) {
	f, e := s.open(name, limit)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	return io.ReadAll(io.LimitReader(f, limit+1))
}

func (s *service) list(name string) ([]string, error) {
	info, err := s.root.Lstat(name)
	if err != nil {
		return nil, err
	}
	if !info.IsDir() {
		return nil, os.ErrInvalid
	}
	f, e := s.root.Open(name)
	if e != nil {
		return nil, e
	}
	defer f.Close()
	names, e := f.Readdirnames(-1)
	sort.Strings(names)
	return names, e
}

func (s *service) readPost(session, round string) (post, json.RawMessage, int) {
	var p post
	dir := session + "/" + round
	if !sessionRE.MatchString(session) || !roundRE.MatchString(round) || !s.dir(session) || !s.dir(dir) {
		return p, nil, 404
	}
	data, e := s.metadata(dir+"/round.json", 4*MiB)
	if e != nil {
		return p, nil, 404
	}
	if json.Unmarshal(data, &p) != nil || p.Schema != 1 || p.Session != session || p.Round != round || p.Token == "" || p.Project.ID == "" || p.Images == nil {
		return p, nil, 409
	}
	for _, i := range p.Images {
		if !imageRE.MatchString(i.Name) || i.ID == "" || !s.regular(dir+"/"+i.Name) {
			return p, nil, 409
		}
	}
	return p, data, 200
}

func (p post) screen(id string) (image, bool) {
	for _, i := range p.Images {
		if i.ID == id {
			return i, true
		}
	}
	return image{}, false
}

func (p post) folder() string { return p.Session + "/" + p.Round }

func (s *service) receipt(p post, id string) (message, int) {
	var m message
	base := p.folder() + "/messages"
	path := base + "/" + id
	if !uuidRE.MatchString(id) || !s.dir(base) || !s.dir(path) {
		return m, 404
	}
	b, e := s.metadata(path+"/message.json", 8192)
	if e != nil {
		return m, 404
	}
	if json.Unmarshal(b, &m) != nil || m.Schema != 1 || m.ID != id || m.Token != p.Token || len(m.Files) == 0 {
		return m, 409
	}
	if _, ok := p.screen(m.Screen); !ok {
		return m, 409
	}
	for k := range m.Files {
		if !part(k) || !s.regular(path+"/"+k) {
			return m, 409
		}
	}
	return m, 200
}

func (s *service) describe(p post, raw json.RawMessage) (entry, int) {
	v := entry{Post: raw, Messages: []message{}, created: p.Created}
	names, e := s.list(p.folder() + "/messages")
	if e != nil && !errors.Is(e, os.ErrNotExist) {
		return v, 404
	}
	for _, id := range names {
		if !uuidRE.MatchString(id) {
			continue
		}
		if m, status := s.receipt(p, id); status == 200 {
			v.Messages = append(v.Messages, m)
		} else {
			v.Skipped++
		}
	}
	sort.SliceStable(v.Messages, func(i, j int) bool { return v.Messages[i].Created < v.Messages[j].Created })
	return v, 200
}

func (s *service) timeline(w http.ResponseWriter) int {
	sessions, e := s.list(".")
	if e != nil {
		return 500
	}
	turns := []entry{}
	skipped := 0
	for _, session := range sessions {
		if !sessionRE.MatchString(session) {
			continue
		}
		rounds, e := s.list(session)
		if e != nil {
			skipped++
			continue
		}
		for _, round := range rounds {
			if !roundRE.MatchString(round) {
				continue
			}
			p, raw, status := s.readPost(session, round)
			if status != 200 {
				skipped++
				continue
			}
			item, status := s.describe(p, raw)
			if status != 200 {
				skipped++
				continue
			}
			turns = append(turns, item)
			skipped += item.Skipped
		}
	}
	sort.SliceStable(turns, func(i, j int) bool { return turns[i].created < turns[j].created })
	// Encode one entry at a time, avoiding a second copy of the timeline.
	fmt.Fprint(w, "{\"turns\":[")
	enc := json.NewEncoder(w)
	for i := range turns {
		if i != 0 {
			fmt.Fprint(w, ",")
		}
		if enc.Encode(turns[i]) != nil {
			return 200
		}
	}
	fmt.Fprintf(w, "],\"skipped\":%d}", skipped)
	return 200
}

// Verify the same open file before sending any bytes. Both passes use bounded buffers.
func (s *service) verified(name, digest string) (*os.File, int) {
	f, e := s.open(name, 48*MiB)
	if e != nil {
		return nil, 404
	}
	h := sha256.New()
	if _, e = io.Copy(h, f); e != nil || hex.EncodeToString(h.Sum(nil)) != digest {
		f.Close()
		return nil, 409
	}
	if _, e = f.Seek(0, 0); e != nil {
		f.Close()
		return nil, 500
	}
	return f, 200
}

func (s *service) stream(w http.ResponseWriter, name, digest, kind string) int {
	f, status := s.verified(name, digest)
	if status != 200 {
		return status
	}
	defer f.Close()
	w.Header().Set("Content-Type", kind)
	if st, e := f.Stat(); e == nil {
		w.Header().Set("Content-Length", fmt.Sprint(st.Size()))
	}
	io.Copy(w, f)
	return 200
}

func (s *service) handle(w http.ResponseWriter, r *http.Request, action *string) int {
	if r.Header.Get("Origin") != "" || r.Header.Get("Sec-Fetch-Site") != "" {
		return 403
	}
	if strings.ContainsAny(r.RequestURI, "%?") {
		return 404
	}
	if r.Method == "GET" && r.RequestURI == "/v1/timeline" {
		*action = "timeline"
		return s.timeline(w)
	}
	a := strings.Split(r.RequestURI, "/")
	if len(a) < 5 || a[0] != "" || a[1] != "v1" || a[2] != "posts" {
		return 404
	}
	upload := r.Method == "POST" && len(a) == 6 && a[5] == "messages"
	if !upload && r.Method != "GET" {
		return 405
	}
	p, raw, status := s.readPost(a[3], a[4])
	if status != 200 {
		return status
	}
	if upload {
		*action = "reply"
		return s.upload(w, r, p)
	}
	if len(a) == 5 {
		*action = "post"
		item, status := s.describe(p, raw)
		if status == 200 {
			json.NewEncoder(w).Encode(item)
		}
		return status
	}
	if len(a) == 7 && a[5] == "images" {
		*action = "original"
		for _, i := range p.Images {
			if i.Name == a[6] {
				return s.stream(w, p.folder()+"/"+i.Name, i.Hash, "image/png")
			}
		}
	}
	if len(a) == 8 && a[5] == "messages" && part(a[7]) {
		*action = "attachment"
		m, status := s.receipt(p, a[6])
		if status != 200 {
			return status
		}
		digest, ok := m.Files[a[7]]
		if !ok {
			return 404
		}
		kind := map[string]string{"ink.png": "image/png", "note.txt": "text/plain; charset=utf-8", "voice.m4a": "audio/mp4"}[a[7]]
		return s.stream(w, p.folder()+"/messages/"+m.ID+"/"+a[7], digest, kind)
	}
	return 404
}

func (s *service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	action := "unknown"
	status := s.handle(w, r, &action)
	if status >= 400 {
		w.WriteHeader(status)
		fmt.Fprintf(w, "{\"error\":%d}", status)
	}
	s.requests.Println(action, status)
}

func main() {
	if len(os.Args) < 2 || len(os.Args) > 3 {
		log.Fatal("usage: sync-server <project>/.feedback/exchange [port]")
	}
	path := filepath.Clean(os.Args[1])
	for _, name := range []string{path, filepath.Dir(path)} {
		st, e := os.Lstat(name)
		if e != nil || !st.IsDir() {
			log.Fatal("expected a local exchange directory")
		}
	}
	if filepath.Base(path) != "exchange" || filepath.Base(filepath.Dir(path)) != ".feedback" {
		log.Fatal("expected .feedback/exchange")
	}
	root, e := os.OpenRoot(path)
	if e != nil {
		log.Fatal(e)
	}
	defer root.Close()
	port := "47831"
	if len(os.Args) == 3 {
		port = os.Args[2]
	}
	ln, e := net.Listen("tcp4", "127.0.0.1:"+port)
	if e != nil {
		log.Fatal(e)
	}
	output := os.Stdout
	if port == "0" {
		// The demo uses stdout exclusively to discover the ephemeral port.
		fmt.Println(ln.Addr().(*net.TCPAddr).Port)
		output = os.Stderr
	}
	srv := http.Server{
		Handler: &service{
			root:     root,
			uploads:  make(chan struct{}, 2),
			requests: log.New(output, "", log.LstdFlags),
		},
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       60 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    32 << 10,
	}
	log.Fatal(srv.Serve(ln))
}
