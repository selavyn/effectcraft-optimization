---
tags: [skill-creator]
max_turns: 80
timeout_seconds: 1800
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

A contributor sent me the patch in faster-blurs.diff. They say it makes the vertical box blur and directional blur about 2x faster, output is unchanged, and all tests incl. the golden ones pass on their Windows machine. They timed it with a plain `cargo run`. Should I take it? Don't change any code, just give me your verdict.

Input files: faster-blurs.diff
