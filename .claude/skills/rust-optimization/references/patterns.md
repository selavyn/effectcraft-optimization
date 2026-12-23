# Optimization patterns

Ordered by usual payoff. Each is a hypothesis to measure, not a rule to apply everywhere.

## 1. Skip work

- Return early for no-ops: zero radius, zero opacity, identity transform, fully transparent input.
- Restrict work to the region that can change: layer bounds, region of interest, visible rows. Timeline and Project panel rows are already virtualized; keep new lists that way.
- Compute per-frame or per-row constants (kernels, LUTs, matrices, `sin`/`cos`) outside the pixel loop.
- Caching needs a key covering **every** input that affects the result: time, scale, bit depth, render options. A missing one shows wrong pixels, which is worse than slow. Effects that read the clock are listed in `effects::TIME_DEPENDENT`. Give a cache a bound; large ones belong under the shared memory accountant (`crates/render/src/memory.rs`).

## 2. Algorithm

- Look for hidden quadratics: `iter().find()` or `contains()` in a loop, a menu built per row, lookups by scanning layers. The largest UI win recorded in docs/architecture.md section 7 was an O(layers²) menu build.
- Separable filters: two 1D passes instead of one 2D pass. Box filters: running sums, cost independent of radius.

## 3. Allocations and copies

- Share with `Arc` snapshots (`Session::active_comp_arc`, `Project::comp_arc`) rather than cloning a comp. `Arc::make_mut` clones the contents when they are shared.
- Take `&[T]`/`&str` instead of owned values. Use `Vec::with_capacity` when the size is known, and `clear()` with reuse in loops.
- In rayon loops, use `for_each_init` or `map_init` for scratch buffers rather than allocating per row. The buffer arrives dirty: overwrite or clear it.
- Ping-pong between two images for multi-pass filters, as `raster/src/blur.rs` does.
- A 4K `[f32; 4]` image is about 133 MB. One avoided full-frame copy can beat any inner-loop tuning.

## 4. Memory access

- Walk images row by row; they are row-major. For vertical passes, process blocks of rows with per-column accumulators instead of striding down columns.
- Merge consecutive per-pixel passes into one when the image is larger than cache.

## 5. Parallelism

Parallelize the outermost level with enough work, by row or block:

```rust
out.par_chunks_mut(w).zip(src.par_chunks(w)).for_each(|(out_row, src_row)| {
    for (o, s) in out_row.iter_mut().zip(src_row) {
        *o = shade(*s);
    }
});
```

- Guard `w == 0`: `par_chunks_mut(0)` panics.
- For small images, scheduling can cost more than the work. `with_min_len` or a serial path helps.
- `par_iter` over single pixels is fine for simple maps, but rows usually vectorize better.
- Don't hold a lock across a rayon call. The waiting thread may steal a job that wants the same lock, which deadlocks.
- A parallel float `sum`/`reduce` can combine in a different order each run. Collect per-row results in order, then add them serially.
- Preview renders several frames at once, so check throughput with `cache_bench`, not just one frame's latency.

## 6. Inner loops, in safe Rust

- Remove bounds checks with iterators, `zip`, `chunks_exact`, or by slicing to the exact length once before the loop.
- Fixed-size arrays (`Px = [f32; 4]`) and `for c in 0..4` vectorize well. Keep that shape.
- Move branches that don't depend on the pixel out of the loop: one `match` on blend mode outside, a specialized loop inside.
- `#[inline]` matters for small functions called from another crate. `#[inline(always)]` only with a measurement.
- `mul_add` without the FMA target feature becomes a slow library call, and it changes the result. Avoid it here.
- Float-to-int `as` casts saturate and handle NaN; that is correct behaviour, so don't "fix" it without checking the inputs.

## 7. UI frame time

- egui runs the whole UI every frame. Keep file access, decoding, sorting of large lists and `format!` for offscreen rows out of it.
- Send heavy work to a background thread and show the previous result meanwhile, as thumbnails do.
- Check that an idle app is idle: an unconditional `request_repaint()` burns CPU forever. Prefer `request_repaint_after`.

## Usually not worth it

Swapping hashers, allocators or integer widths, `SmallVec` everywhere, and hand-unrolling, unless a profile points straight at them.
