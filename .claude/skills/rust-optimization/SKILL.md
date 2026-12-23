---
name: rust-optimization
description: Measure-first workflow for making EffectCraft's Rust code faster or lighter - CPU time, memory, allocations, UI frame time, GPU compositing, startup, binary size and compile time - without changing rendered pixels. Use whenever the user wants to optimize, profile, benchmark or speed up anything in this repo, or says something is slow, laggy, janky, stutters, eats RAM, drops frames, exports slowly or takes too long to build, even if they never say "optimization". Also use when reviewing a change that claims to be faster, or when adding rayon, caching, SIMD or unsafe for speed.
---

# Rust optimization in EffectCraft

Two things go wrong most often: optimizing code that isn't the bottleneck, and making code faster by quietly changing its output. The workflow guards against both.

AGENTS.md still applies. If the user asked only for analysis, stop after step 3 and report.

## Workflow

1. **Name the slow operation and its metric.** "Slow" becomes, say, "ms/frame for Gaussian Blur at 1080p, 32 bpc". Pick the matching benchmark below.
2. **Record a baseline** in release, before editing. Keep the numbers, the exact command, and reference output for step 6.
3. **Locate the cost.** Use the benchmark's per-layer/per-effect breakdown first, then a profiler ([references/profiling.md](references/profiling.md)). Reading code gives hypotheses, not hotspots. Estimate the ceiling: a function taking 5% of the time can save at most 5%.
4. **Pick the highest fix that works:** don't do the work (cache, early-out, cull, skip offscreen) → better algorithm → fewer allocations and copies → better memory access → parallelism → micro-tuning. Read [references/patterns.md](references/patterns.md) before writing the change.
5. **Make one change at a time**, so each number has one cause.
6. **Check the output, then re-measure** with the same command, on the same machine, under similar load. Gain within run-to-run noise: revert it. Complexity with no measurable gain is a loss.

## Pick the benchmark

Build the CLI once with `cargo build --release -p effectcraft-cli`. Cold builds take minutes (LTO, one codegen unit), so run them in the background. Below, `cli` is `target/release/effectcraft-cli`.

| Slow thing | Command |
|---|---|
| One frame, one layer, one effect | `cli bench F.ecproj --comp C --time S --n 10` (no project: the demo) |
| Playback, layer cache | the same with `--play 30`: with and without the cache |
| CPU against GPU compositor | `cli bench --gpu` |
| Open, save, undo, timeline, panels, startup | `cli bench --ops` (`--small` for a quick check) |
| Roto Brush | `cli bench --roto` |
| Whole renders | `cargo xtask bench --repeat 5` (`--quick`, `--scenario layers`, `--project F --comp C`) |
| RAM preview fill, playback in the app | `cargo run --release -p effectcraft-ui-egui --example cache_bench -- [--gpu] [--play SECS]` |
| Render Queue | `cargo run --release -p effectcraft-ui-egui --example rq_bench -- --renderer cpu` |
| Many-layer EXR | `cargo run --release -p effectcraft-ui-egui --example exr_layers_bench -- --run` |

Nothing fits? Write a small timing example in the scratchpad or, if it's worth keeping, in the crate's `examples/`. Don't add a benchmarking dependency unasked.

`xtask bench` appends to `target/bench/results.jsonl`. Copy that file aside as the baseline, then pass it to `--compare`.

**On Windows `xtask bench` records wall time only**, so `--fail-over` always refuses. For CPU time and peak memory, wrap the CLI:

```powershell
pwsh .claude/skills/rust-optimization/scripts/measure.ps1 -Runs 5 -Exe target/release/effectcraft-cli.exe -Arguments bench,--n,10
```

### Trustworthy numbers

- Dev builds don't predict release: hot crates are at `opt-level = 3` in dev, but the rest is not and there is no LTO.
- Report the median and the spread of at least 5 runs. Close other heavy work; wall time on a busy machine is noise.
- Know which caches are warm. The layer cache, RAM preview and disk cache can hide a slow renderer or make a no-op look like a win.
- Wall time down but CPU time up means you bought speed with cores. That can hurt preview, where several frames render at once.

## Keep the output identical

Assume pixels must match bit for bit unless the user accepts a difference.

- **A green Windows test run does not prove it.** The golden hashes in `crates/effects/tests/it/golden/` exist only for Linux x86_64 and Apple silicon. On Windows those tests check determinism only.
- So compare renders from before and after yourself. Use float EXR, because 8-bit PNG hides small drift:

  ```powershell
  target/release/effectcraft-cli.exe render F.ecproj --comp C --start 0 --end 1 --format exr --exr-depth float --out before/f.exr
  ```

  Render to `after/` with the new build and compare with `Get-FileHash`. First render twice with the *old* build: if those hashes differ, the files aren't comparable this way. `rq_bench` also prints a pixel hash.
- Changes that move float bits: reordering or regrouping sums, `mul_add`, replacing a division by a reciprocal, `f64` → `f32`, approximated `sin`/`exp`/`powf`, and changing block sizes in running-sum code (`raster/src/blur.rs`).
- NaN, infinity, values above 1.0 and zero-size images are real inputs here. `max().min()` and `clamp()` treat NaN differently, and the code relies on it.
- If output must change: say so, get the user's OK, bump `RENDER_VERSION` in `crates/render/src/disk_cache.rs` (otherwise users see stale cached frames), and re-pin the goldens as docs/testing.md describes. Never bless goldens just to get a green run.
- The CPU renderer is the reference for the GPU one. Change the maths in one and the other must follow; run the `effectcraft-gpu` tests.

## Project limits

- `unsafe_code = "forbid"` across the workspace: no `get_unchecked`, no `std::arch` intrinsics. Help the compiler vectorize safe code instead.
- L0–L4 crates build for wasm32, where there may be no threads. Use `web_time::Instant`, not `std::time::Instant`, in code that ships there.
- Non-test code should not panic, so don't trade a checked path for `unwrap` or unchecked indexing.
- Don't silence lints. `cognitive_complexity` and `too_many_arguments` are denied; split a hot function into `#[inline]` helpers.
- No timing assertions in tests. Guard an optimization with a behaviour test: same output as the simple version, or a count of work done.
- A new dependency needs an allowed licence, and shared codecs live in storytold/craft-libs. Prefer what is already here (`rayon`, `bytemuck`).
- Don't change `[profile.*]` in `Cargo.toml` to win a benchmark; propose it separately with its build-time and size cost.

## Finish

Run `cargo fmt`, then clippy and tests for the crates you changed. Report:

| Metric | Before | After | Change |
|---|---|---|---|

Add the command and machine, how output was compared, and any cost (memory, complexity, a slower case). Say plainly what was not measured. If nothing helped, report that: a ruled-out hypothesis is a useful result.
