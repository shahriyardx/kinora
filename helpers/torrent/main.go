// kinora-torrent downloads a torrent and serves its files over local HTTP so a player can stream them while they download.
// Usage: kinora-torrent <magnet-or-.torrent-path> <download-dir>
// It prints one JSON object per line on stdout: files, ready, stats, error.
package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/anacrolix/torrent"
)

var videoExt = map[string]bool{".mkv": true, ".mp4": true, ".avi": true, ".mov": true, ".webm": true, ".m4v": true, ".ts": true, ".wmv": true, ".flv": true, ".mpg": true, ".mpeg": true, ".mp3": true, ".flac": true, ".m4a": true}

func emit(v map[string]any) {
	b, _ := json.Marshal(v)
	fmt.Println(string(b))
}

func fail(err error) {
	emit(map[string]any{"event": "error", "message": err.Error()})
	os.Exit(1)
}

func main() {
	if len(os.Args) < 3 {
		fail(fmt.Errorf("usage: kinora-torrent <magnet|file.torrent> <dir>"))
	}
	source, dir := os.Args[1], os.Args[2]

	// Kinora keeps our stdin open; when it closes the app is gone, so stop too.
	go func() {
		io.Copy(io.Discard, os.Stdin)
		os.Exit(0)
	}()

	cfg := torrent.NewDefaultClientConfig()
	cfg.DataDir = dir
	cfg.Seed = false
	client, err := torrent.NewClient(cfg)
	if err != nil {
		fail(err)
	}
	defer client.Close()

	var t *torrent.Torrent
	if strings.HasPrefix(source, "magnet:") {
		t, err = client.AddMagnet(source)
	} else {
		t, err = client.AddTorrentFromFile(source)
	}
	if err != nil {
		fail(err)
	}

	select {
	case <-t.GotInfo():
	case <-time.After(3 * time.Minute):
		fail(fmt.Errorf("no metadata after 3 minutes; the torrent may have no peers"))
	}

	files := []map[string]any{}
	for i, f := range t.Files() {
		if videoExt[strings.ToLower(filepath.Ext(f.DisplayPath()))] {
			files = append(files, map[string]any{"index": i, "path": f.DisplayPath(), "length": f.Length()})
		} else {
			f.SetPriority(0) // torrent.PiecePriorityNone: do not download extras
		}
	}
	if len(files) == 0 {
		fail(fmt.Errorf("the torrent contains no video or audio files"))
	}
	emit(map[string]any{"event": "files", "name": t.Name(), "files": files})

	mux := http.NewServeMux()
	mux.HandleFunc("/file/", func(w http.ResponseWriter, r *http.Request) {
		i, err := strconv.Atoi(strings.TrimPrefix(r.URL.Path, "/file/"))
		if err != nil || i < 0 || i >= len(t.Files()) {
			http.NotFound(w, r)
			return
		}
		f := t.Files()[i]
		f.Download()
		rd := f.NewReader()
		defer rd.Close()
		rd.SetResponsive()
		rd.SetReadahead(16 << 20)
		http.ServeContent(w, r, f.DisplayPath(), time.Time{}, rd)
	})
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		fail(err)
	}
	go http.Serve(ln, mux)
	emit(map[string]any{"event": "ready", "port": ln.Addr().(*net.TCPAddr).Port})

	last := t.BytesCompleted()
	for range time.Tick(time.Second) {
		done := t.BytesCompleted()
		s := t.Stats()
		emit(map[string]any{"event": "stats", "peers": s.ActivePeers, "done": done, "total": t.Length(), "rate": done - last})
		last = done
	}
}
