# Publishing the flight files

```sh
python3 tools/release.py          # show what would change publicly
python3 tools/release.py --push   # publish; only when the user asks
```

- `tools/release_manifest.txt` is the complete list of public files. Add a new
  top-level flight script there or players will not get it.
- Files come from the committed ref (`--ref`, default `HEAD`), not the working
  tree, so commit first.
- The public repo is replaced by exactly the listed files; anything else there
  is removed.
- Update `readme.md` here when behavior players see changes.
- Never edit the public repo directly: the next release would overwrite it.
  A pull request merged there must be copied back here first.
