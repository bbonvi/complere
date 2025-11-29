# Benchmarks

## Run

```bash
# Plenary.curl baseline (~477ms)
nvim --headless -c "lua require('complere.bench.plenary_bench').run()" -c "qa"

# Thread pool approach (~327ms)
nvim --headless -c "lua require('complere.bench.threadpool_bench').run()" -c "qa"
```

## Requirements

```bash
sudo pacman -S lua51-sec
```
