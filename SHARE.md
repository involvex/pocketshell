# Share draft — SFTP archive ops (do not post without review)

Draft copy for a future release announcement. Not posted anywhere.

## Short post

PocketShell update: the SFTP browser can now create and extract archives
right on your host — zip, tar, and tar.gz from a file, a folder, or a
multi-selection, over SSH exec (with a PowerShell fallback for Windows
hosts like `Compress-Archive`). No more downloading a whole folder file by
file just to grab a copy.

## Try it

1. Connect to a host and open the SFTP browser.
2. Long-press (or use the ⋮ menu on) a file or folder → **Create archive…**
3. Or select several items and tap the archive icon in the selection bar.
4. On any `.zip` / `.tar` / `.tar.gz`, choose **Extract…** to unpack it
   into a sibling folder.

## Notes

- Archives are created on the host; download the single archive file like
  any other file when you need a local copy.
- If the host has neither `zip`/`tar` (POSIX) nor PowerShell archive
  support, the app says so instead of failing silently.
