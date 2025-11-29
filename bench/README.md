# Benchmarks

## Run

```bash
# Compare http.lua vs plenary.curl (30 iterations, ~1 min)
nvim --headless -c "lua require('complere.bench.comparison_bench').run()" -c "qa"
```

## Requirements

```bash
sudo pacman -S lua51-sec
```
