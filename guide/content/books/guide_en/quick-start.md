# Start here

## Prepare a file

Use a D4 file, or create one from a coordinate-sorted BAM/CRAM with its index. CRAM also needs the matching FASTA and `.fai` index. See [Creating D4 files](creating-d4.md).

Before comparing files, confirm their reference assembly and processing settings. D4 files do not record the assembly.

## Open and inspect

1. Install a package from [GitHub Releases](https://github.com/kojix2/d4-plot/releases).
2. Drop one or more `.d4` files onto the welcome screen, or choose **Open D4** and select them. To convert BAM/CRAM, choose **Create D4**, then **Add to view** when it finishes.
3. Enter a region such as `chr1:100000-200000` and choose **Go**. Enter only `chr1` to show the chromosome.
4. Select a track by its title or in the track list. Enable **Shared Y** to compare heights across tracks.
5. Hover over the signal to inspect a bin mean. Zoom in for narrow peaks.

| Windows | macOS | Linux |
| --- | --- | --- |
| ![Two tracks from a test D4 (Windows)](../../screenshots/windows/en/overview.png) | ![Two tracks from a test D4 (macOS)](../../screenshots/macos/en/overview.png) | ![Two tracks from a test D4 (Linux)](../../screenshots/ubuntu/en/overview.png) |

The screenshot uses `spec/fixtures/rust-multitrack.d4`. Each track has its own Y scale.

## Navigate and export

Use **Back**, **Forward**, the zoom controls, or **Whole chromosome**. Drag to pan; Shift-drag or right-drag to select a range. With plot focus, Left/Right pan, `+`/`-` zoom, Home shows the chromosome, and Escape cancels a load or drag.

- **Open D4** adds tracks from one or more files without replacing the current view.
- **Annotations** opens a local GFF3, GTF, or BED file. Select public genes from the **Public genome** list at the beginning of the navigation row.
- **Export bins** saves the selected track's displayed bin means as bedGraph.
- **Save plot as SVG** saves all visible tracks and annotations, including rows outside the scrolled viewport.

See [Viewing tracks](viewing-tracks.md) for scales and navigation, and [Annotations and export](annotations-and-export.md) for formats and coordinates.

## If a result looks wrong

| Symptom | Check |
| --- | --- |
| D4 does not open | File exists, is readable, and was fully written. |
| BAM/CRAM conversion fails | Coordinate order, index, and CRAM reference/FAI. |
| Tracks do not align | Assembly and chromosome spelling (`chr1` differs from `1`). |
| Peak looks flat | Zoom in or increase bin count in **Settings**. |
| Heights look inconsistent | Use **Shared Y** or a fixed Y range. |
