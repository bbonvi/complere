# Complere

LLM-powered inline autocompletion plugin for Neovim. Focuses on ultra-low-latency by using a raw libuv HTTP client instead of standard approaches.

## Why

Existing AI completion plugins are slow. The bottleneck is often the HTTP client layer. Complere uses luasec+luasocket in libuv's thread pool with TCP_NODELAY to minimize latency. Preliminary benchmarks show 31% improvement over plenary.curl.

## Status

- Phase 1: validating HTTP client latency (31% faster than plenary.curl in benchmarks).
