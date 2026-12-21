# WebAssembly probes

Entry points of BrewQuiver compiled to WebAssembly with
[WasmTarget.jl](https://github.com/GroupTherapyOrg/WasmTarget.jl), run in Node and compared
with native Julia. This folder is its own environment, not a dependency of the package.

```bash
julia --project=wasm -e 'using Pkg; Pkg.instantiate()'
julia --project=wasm wasm/run.jl            # all the probes, or name some: p2 p3
```

Julia 1.12 or 1.13 (as WasmTarget) and Node 22 or later are needed. Each probe prints its
compile time, the size of the `.wasm` and the native and wasm results, or the verifier
errors of its rejection, whose full text is written to `wasm/build/<probe>.rejection.txt`.
The run fails if a probe does not compile or its result differs from native, except for
the probes marked `gap = true`, known not to compile yet. CI runs them
(`.github/workflows/wasm.yml`). See "WebAssembly" in `CONTRIBUTING.md` for what keeps the
code compilable.

The probes with a `String` argument are compiled through an entry taking a JavaScript
string (`p3_js`, `p7_js`), converted with `WasmTarget.from_js_string`. The Node runner (`run.mjs`)
gives the module the host functions of WasmTarget's runtime that it may import (a stack
trace and the console for errors, and Dart's helper to make JavaScript strings of the
module's strings).

The demo of the documentation, "Try it in your browser" (`docs/src/demo`), runs the
parti-gyle of `examples/fullers_partigyle.jl` in the browser. Its entries are in
`probes.jl` (`demo_load`, `demo_input`, `demo_set`, `demo_result`), sharing the quiver and
its brew between calls. `run.jl` checks them as one module (the probe `demo`): a sequence of
calls as the page makes them, run in Node and natively, comparing every result.
`demo.jl` builds the page's files, the file of quivers of the example and the module,
into `docs/src/demo`; the docs workflow runs it before building the site, and caches the two
files, keyed by what they are made from (BrewQuiver's code, the example, `probes.jl`,
`demo.jl` and the resolved environment), so that it compiles again only when one changes.

| Probe | What it computes |
|:------|:-----------------|
| `p1(g, alpha, sg, minutes, litres)` | the Tinseth IBU of a hop addition (BrewingFormulas) |
| `p2(pale_kg)` | the original gravity of `:chilled`, building the single batch of `examples/single_batch.jl` and brewing it |
| `p3(json)` | the same, reading the quiver from a file of quivers |
| `p4(factor)` | the same, after scaling the pale malt by `factor` and brewing again with `rebrew!` |
| `p5(start)` | the length of the brew day (`makespan` of `timeline`), starting at `start` minutes |
| `p6(og)` | the mass of pale malt that `solve!` finds for an original gravity |
| `p7(measure, value, unit)` | the same, for a target given by names, as a graphical application gives it: `("gravity", 12.5, "plato")` |
| `p8(pale_kg)` | the estimated pH of the mash (`mash_ph`) of the single batch |
