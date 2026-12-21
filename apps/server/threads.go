package main

import (
	"crypto/rand"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"regexp"
	"strings"
	"time"
	"unicode"
)

const starts = ".threads"

var topicRE = regexp.MustCompile("^ipad-[0-9a-f]{32}$")

type opening struct {
	Project string `json:"project"`
	Target  string `json:"target"`
	Title   string `json:"title"`
	Created string `json:"created"`
}

func (o opening) valid(id string) bool {
	_, err := time.Parse(time.RFC3339Nano, o.Created)
	return err == nil && o.Project == id && topicRE.MatchString(o.Target) &&
		len(o.Title) <= 512 && strings.TrimSpace(o.Title) != "" && strings.IndexFunc(o.Title, unicode.IsControl) < 0
}

func (s *service) openings(w http.ResponseWriter, r *http.Request) int {
	switch r.Method {
	case "GET":
		names, err := s.list(starts)
		if err != nil && !os.IsNotExist(err) {
			return 500
		}
		fmt.Fprint(w, "[")
		sep := ""
		for _, name := range names {
			if !topicRE.MatchString(strings.TrimSuffix(name, ".json")) || !strings.HasSuffix(name, ".json") {
				continue
			}
			b, e := s.metadata(starts+"/"+name, 4096)
			var o opening
			if e != nil || json.Unmarshal(b, &o) != nil || !o.valid(s.projectID) || o.Target+".json" != name {
				continue
			}
			fmt.Fprint(w, sep)
			json.NewEncoder(w).Encode(o)
			sep = ","
		}
		fmt.Fprint(w, "]")
		return 200
	case "POST":
		if r.Header.Get("Content-Type") != "application/json" {
			return 415
		}
		b, e := io.ReadAll(io.LimitReader(r.Body, 4097))
		var o opening
		if e != nil || len(b) > 4096 || json.Unmarshal(b, &o) != nil || !o.valid(s.projectID) {
			return 400
		}
		if e = s.root.Mkdir(starts, 0700); e != nil && !os.IsExist(e) {
			return 500
		}
		if !s.dir(starts) {
			return 409
		}
		tmp := fmt.Sprintf("%s/.%x", starts, rand.Text())
		f, e := s.root.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if e != nil {
			return 500
		}
		defer s.root.Remove(tmp)
		e = json.NewEncoder(f).Encode(o)
		if err := f.Close(); e != nil || err != nil {
			return 500
		}
		dest := starts + "/" + o.Target + ".json"
		if e = s.root.Link(tmp, dest); e != nil {
			if !os.IsExist(e) {
				return 500
			}
			existing, err := s.metadata(dest, 4096)
			var old opening
			if err != nil || json.Unmarshal(existing, &old) != nil || old != o {
				return 409
			}
		}
		fmt.Fprint(w, "{}")
		return 200
	default:
		return 405
	}
}
