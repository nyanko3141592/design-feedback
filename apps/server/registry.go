package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
)

type projectInfo struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}
type registration struct {
	Root string `json:"root"`
	Name string `json:"name,omitempty"`
}
type registry struct {
	Projects []projectInfo `json:"projects"`
	services map[string]*service
}

func loadRegistry(path string) (*registry, error) {
	path = filepath.Clean(path)
	var config struct {
		Projects []registration `json:"projects"`
	}
	if filepath.Ext(path) == ".json" {
		data, err := os.ReadFile(path)
		if err != nil {
			return nil, err
		}
		if err = json.Unmarshal(data, &config); err != nil {
			return nil, err
		}
	} else {
		if filepath.Base(path) != "exchange" || filepath.Base(filepath.Dir(path)) != ".feedback" {
			return nil, fmt.Errorf("expected .feedback/exchange or projects.json")
		}
		root, err := filepath.Abs(filepath.Dir(filepath.Dir(path)))
		if err != nil {
			return nil, err
		}
		config.Projects = []registration{{Root: root}}
	}
	if len(config.Projects) == 0 {
		return nil, fmt.Errorf("register at least one project")
	}
	reg := &registry{services: make(map[string]*service)}
	// Keep the upload memory bound global across all project endpoints.
	slots := make(chan struct{}, 2)
	for _, item := range config.Projects {
		if !filepath.IsAbs(item.Root) {
			return nil, fmt.Errorf("project root must be absolute")
		}
		dir := filepath.Join(item.Root, ".feedback")
		exchange := filepath.Join(dir, "exchange")
		for _, name := range []string{dir, exchange} {
			if st, e := os.Lstat(name); e != nil || !st.IsDir() {
				return nil, fmt.Errorf("not an exchange directory: %s", name)
			}
		}
		file := filepath.Join(dir, "project.json")
		if st, e := os.Lstat(file); e != nil || !st.Mode().IsRegular() || st.Size() > 65536 {
			return nil, fmt.Errorf("invalid project metadata: %s", file)
		}
		var p projectInfo
		b, e := os.ReadFile(file)
		if e != nil || json.Unmarshal(b, &p) != nil || !uuidRE.MatchString(p.ID) || reg.services[p.ID] != nil {
			return nil, fmt.Errorf("invalid or duplicate project ID: %s", file)
		}
		if name := strings.TrimSpace(item.Name); name != "" {
			p.Name = name
		}
		if p.Name == "" {
			p.Name = filepath.Base(item.Root)
		}
		root, e := os.OpenRoot(exchange)
		if e != nil {
			return nil, e
		}
		reg.Projects = append(reg.Projects, p)
		reg.services[p.ID] = &service{root: root, projectID: p.ID, uploads: slots}
	}
	return reg, nil
}

func (reg *registry) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	if r.Header.Get("Origin") != "" || r.Header.Get("Sec-Fetch-Site") != "" {
		w.WriteHeader(403)
		fmt.Fprint(w, `{"error":403}`)
		return
	}
	if r.Method == "GET" && r.RequestURI == "/v1/projects" {
		json.NewEncoder(w).Encode(reg)
		return
	}
	// Old clients always stay on the first registration. Never search other
	// roots for a missing session, even on a read.
	id := reg.Projects[0].ID
	if rest, ok := strings.CutPrefix(r.RequestURI, "/projects/"); ok {
		key, suffix, found := strings.Cut(rest, "/")
		if !found || reg.services[key] == nil {
			w.WriteHeader(404)
			fmt.Fprint(w, `{"error":404}`)
			return
		}
		id = key
		r.RequestURI = "/" + suffix
	}
	reg.services[id].ServeHTTP(w, r)
}
