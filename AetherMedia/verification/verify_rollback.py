"""Compare the current checkout with the 0.3.7 playback baseline without network or credentials."""
from hashlib import sha1, sha256
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SRC = ROOT / "AetherMedia/Sources/AetherMedia"


def blob(path):
    contents = path.read_bytes()
    header = f"blob {len(contents)}".encode() + bytes([0])
    return sha1(header + contents).hexdigest()


def sections(text):
    for start, end in [
        ("        .sheet(item: $sourceRequest", "\n    }\n"),
        ("    private func findSources", "    private func loadDetails"),
        ("    private func loadDetails", "    private func toggleWatchlist"),
    ]:
        a = text.index(start)
        b = text.index(end, a)
        # The optional trailer sheet follows the player on the new details page.
        section = text[a:b].partition("        .sheet(isPresented: $showingTrailer)")[0]
        yield sha256(section.strip().encode()).hexdigest()


def verify():
    baseline = json.loads((HERE / "rollback-0.3.7.json").read_text())
    expected = json.loads((HERE / "cloud-device-ipa-0.3.7.json").read_text())
    if baseline["baseline"] != expected["source_commit"]:
        raise SystemExit("The baseline differs from the source commit of the 0.3.7 IPA")
    files = baseline["exact_git_blobs"]
    changed = [name for name, value in files.items()
               if not (ROOT / name).is_file() or blob(ROOT / name) != value]
    for group in ["Services/Providers", "Services/RealDebrid", "Services/Playback", "UI/Views/Player"]:
        changed.extend(str(p.relative_to(ROOT)) for p in (SRC / group).rglob("*.swift")
                       if str(p.relative_to(ROOT)) not in files)
    if changed:
        raise SystemExit("Playback files differ from 0.3.7\n" + "\n".join(changed))
    detail = (SRC / "UI/Views/Detail/MediaDetailView.swift").read_text()
    if list(sections(detail)) != baseline["section_sha256"]:
        raise SystemExit("MediaDetailView source selection or playback handoff changed")
    if "WatchSessionView" in detail or "AutomaticPlayback" in detail:
        raise SystemExit("Unexpected automatic session in MediaDetailView")
    search = (SRC / "UI/Views/Search/SearchView.swift").read_text()
    if "await providerManager.search(query: input)" not in search.rpartition("} else {")[2]:
        raise SystemExit("Search no longer checks enabled providers for ordinary titles")
    print(f"Matched {len(files)} files and three MediaDetailView sections against 0.3.7")


if __name__ == "__main__":
    verify()
