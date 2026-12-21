package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"image/png"
	"io"
)

// Old, fully described posts take the metadata-only path. For sparse posts
// derive missing technical fields without rewriting the shared files.
func (s *service) complete(p *post, data []byte, session, round string) ([]byte, bool) {
	changed := false
	if p.Schema == 0 || p.Session == "" || p.Round == "" || p.Token == "" || p.Project.ID == "" {
		var fields map[string]json.RawMessage
		if json.Unmarshal(data, &fields) != nil {
			return nil, false
		}
		if fields["schema"] == nil {
			p.Schema = 1
		}
		if fields["session"] == nil {
			p.Session = session
		}
		if fields["round"] == nil {
			p.Round = round
		}
		if fields["token"] == nil {
			sum := sha256.Sum256(data)
			p.Token = hex.EncodeToString(sum[:])
		}
		if fields["project"] == nil {
			p.Project.ID = s.projectID
			if p.Project.ID == "" {
				p.Project.ID = "local"
			}
		}
		changed = true
	}
	if p.Schema != 1 || p.Session != session || p.Round != round || p.Token == "" || p.Project.ID == "" || (s.projectID != "" && p.Project.ID != s.projectID) || p.Images == nil {
		return nil, false
	}
	ids, names := map[string]bool{}, map[string]bool{}
	for n := range p.Images {
		i := &p.Images[n]
		path := p.folder() + "/" + i.Name
		if i.ID == "" || ids[i.ID] || names[i.Name] || !imageRE.MatchString(i.Name) || !s.regular(path) {
			return nil, false
		}
		ids[i.ID], names[i.Name] = true, true
		if i.Width == 0 || i.Height == 0 || i.Hash == "" {
			if !s.derive(path, i) {
				return nil, false
			}
			changed = true
		}
		if i.Width <= 0 || i.Height <= 0 || i.Width > 24000000/i.Height {
			return nil, false
		}
	}
	if !changed {
		return data, true
	}
	var fields map[string]json.RawMessage
	var images []map[string]json.RawMessage
	if json.Unmarshal(data, &fields) != nil || json.Unmarshal(fields["images"], &images) != nil {
		return nil, false
	}
	put := func(dst map[string]json.RawMessage, key string, value any) { dst[key], _ = json.Marshal(value) }
	put(fields, "schema", 1)
	put(fields, "session", session)
	put(fields, "round", round)
	put(fields, "token", p.Token)
	if fields["project"] == nil {
		put(fields, "project", map[string]string{"id": p.Project.ID, "name": p.Project.ID})
	}
	for n, i := range p.Images {
		put(images[n], "width", i.Width)
		put(images[n], "height", i.Height)
		put(images[n], "hash", i.Hash)
	}
	put(fields, "images", images)
	out, err := json.Marshal(fields)
	return out, err == nil
}

func (s *service) derive(path string, i *image) bool {
	f, err := s.open(path, 48*MiB)
	if err != nil {
		return false
	}
	defer f.Close()
	h := sha256.New()
	source := io.TeeReader(f, h)
	cfg, err := png.DecodeConfig(source)
	if err != nil || (i.Width != 0 && i.Width != cfg.Width) || (i.Height != 0 && i.Height != cfg.Height) {
		return false
	}
	if _, err = io.Copy(io.Discard, source); err != nil {
		return false
	}
	digest := hex.EncodeToString(h.Sum(nil))
	if i.Hash != "" && i.Hash != digest {
		return false
	}
	i.Hash, i.Width, i.Height = digest, cfg.Width, cfg.Height
	return true
}
