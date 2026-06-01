---
name: affineur-performance-test
description: Use when asked to run, document, or compare affineur performance/load tests, benchmark affineur dashboard endpoints, or investigate affineur latency and throughput regressions in this repository.
---

# Affineur Performance Test

## Workflow

1. Start the Ona service instead of recreating the server command:

```bash
gitpod automations service start affineur
```

2. Confirm it is healthy:

```bash
curl -sf http://localhost:8080/health
```

3. Run load tests with `oha` from the affineur dev shell:

```bash
nix develop .#affineur --command oha --no-tui --no-color -n 3000 -c 100 -t 10s http://localhost:8080/
nix develop .#affineur --command oha --no-tui --no-color -n 3000 -c 100 -t 10s http://localhost:8080/services/affineur.service
```

4. For final verification after a fix, run a larger pass:

```bash
nix develop .#affineur --command oha --no-tui --no-color -n 10000 -c 100 -t 10s http://localhost:8080/
nix develop .#affineur --command oha --no-tui --no-color -n 10000 -c 100 -t 10s http://localhost:8080/services/affineur.service
```

5. Capture the important output in the final summary or PR description:

- success rate
- requests/sec
- size/request
- p50 and p95 latency
- any errors or non-200 responses

## Useful Probes

Check response size and headers:

```bash
curl -s -w 'index HTTP %{http_code} size %{size_download} time %{time_total}\n' -o /tmp/affineur-index.html http://localhost:8080/
curl -s -D /tmp/affineur-style.headers -o /tmp/affineur-style.css http://localhost:8080/style.css
```

Check service logs:

```bash
gitpod automations service logs affineur
```

Check preview URL:

```bash
gitpod environment port list
```

## Interpreting Results

- `/health` mostly measures server overhead.
- `/` measures dashboard rendering, data-source reads, and payload size.
- `/services/affineur.service` measures service-page rendering and payload size.
- Large `DNS+dialup` outliers in `oha` often come from connection setup at high concurrency; compare p50/p95 and payload size before drawing conclusions from p99 alone.

## Validation After Changes

Build affineur before reporting success:

```bash
nix develop .#affineur --command dune build bin/main.exe
nix build .#affineur
```
