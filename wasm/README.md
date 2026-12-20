# WebAssembly probes

Entry points of BrewQuiver compiled to WebAssembly with
[WasmTarget.jl](https://github.com/GroupTherapyOrg/WasmTarget.jl), run in Node and compared
with native Julia. This folder is its own environment, not a dependency of the package.

```bash
julia --project=wasm -e 'using Pkg; Pkg.instantiate()'
julia --project=wasm wasm/run.jl            # all the probes, or name some: p2 p3
```

Node 22 or later is needed. Each probe prints its compile time, the size of the `.wasm` and
the native and wasm results, or the verifier errors of its rejection, whose full text is
written to `wasm/build/<probe>.rejection.txt`. The run fails if a probe does not compile or
its result differs from native.

| Probe | What it computes |
|:------|:-----------------|
| `p1(g, alpha, sg, minutes, litres)` | the Tinseth IBU of a hop addition (BrewingFormulas) |
| `p2(pale_kg)` | the original gravity of `:chilled`, building the single batch of `examples/single_batch.jl` and brewing it |
| `p3(json)` | the same, reading the quiver from a file of quivers |
