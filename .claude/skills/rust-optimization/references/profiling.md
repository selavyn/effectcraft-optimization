# Profiling

Start with `effectcraft-cli bench`: its per-layer and per-effect timings often name the culprit without a profiler.

## Build with symbols

The release profile has no debug info, so a profiler shows few useful names. Override it by environment variable instead of editing `Cargo.toml`, and use a separate target directory so the normal release build isn't invalidated:

```powershell
$env:CARGO_PROFILE_RELEASE_DEBUG = 'line-tables-only'; cargo build --release -p effectcraft-cli --target-dir target/profiling
```

The variable lasts for that shell only. Take final numbers from the normal release build.

## Sampling CPU profilers

Check what is installed first (`Get-Command samply`). Installing a tool is the user's decision: ask.

- **samply** (Windows, macOS, Linux): `samply record target/profiling/release/effectcraft-cli.exe bench --n 50`. Opens the Firefox Profiler UI. On Windows it may need an elevated terminal.
- **Windows Performance Recorder**: `wpr` ships with Windows and needs an elevated terminal: `wpr -start CPU`, run the workload, `wpr -stop trace.etl`. Reading the trace needs Windows Performance Analyzer, a separate install.
- **Linux**: `perf record --call-graph dwarf`, then `perf report`.
- **macOS**: Instruments, Time Profiler.

Make the workload run for several seconds so there are enough samples.

Reading the result:

- *Self* time says where cycles go; *total* time says which caller to change.
- Inlining moves cost into the caller. Line-level info tells them apart.
- Lots of time in rayon's `wait_until`/sleep code means idle workers: too little parallel work, or a serial section holding everyone up.
- `memcpy`, `memset` and allocator frames point at clones, buffer zeroing and per-frame `Vec`s. Look at their callers.
- A flat profile means no single fix. Look for work that can be skipped instead.

## No profiler available

Time suspected sections with temporary `Instant` prints, bisect until the cost is found, then remove them. Accumulate over a whole loop: timing each pixel mostly measures the timer.

`RAYON_NUM_THREADS=1` separates "too much work" from "poor scaling". If one thread is nearly as fast as all of them, the parallel split is the problem.

## Memory

- Windows: `scripts/measure.ps1` reports peak working set.
- Linux and macOS: `cargo xtask bench` reports peak RSS (plus footprint and instructions on macOS).
- Preview caches fill up to a shared budget by design (`crates/render/src/memory.rs`). High use in the app is not a leak by itself; check whether it exceeds the budget or keeps growing after a purge.

## GPU

`cli bench --gpu` compares CPU and GPU ms/frame. GPU work is asynchronous, so CPU timers around a submit measure encoding only; time through a readback, and remember the readback has its own cost. Usual suspects: uploads and readbacks each frame, many small submits, and pipelines or buffers recreated per frame.

## Compile time

`cargo build -p <crate> --timings` writes an HTML report. Typical causes: a crate everything depends on, large generic functions, heavy dependency features. Compare like with like: clean against clean, or the same one-line edit.
