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
string (`p3_js`, `p7_js`, `p9_js`, `p10_js`, `p14_js`, `p15_js`, `p16_js`, `p17_js`), converted with
`WasmTarget.from_js_string`. The Node runner (`run.mjs`)
gives the module the host functions of WasmTarget's runtime that it may import (a stack
trace and the console for errors, and Dart's helper to make JavaScript strings of the
module's strings).

`Project.toml` pins WasmTarget to the last revision of the 0.8.2 that its `[compat]` asks
for, instead of following `main`: `main` is 0.9 since 2026-12-30, which BeerJSON.jl does not
allow yet, so the environment no longer resolves from it. Lift the pin once BeerJSON.jl takes
0.9, and run all the probes again.

A probe whose `args` is a vector of argument tuples is compiled once and run on every
tuple, each result compared with native: that is how `p14`, `p15`, `p16` and `p17` are run on
each of the sample documents of BeerJSON.jl that hold a recipe (all but the two whose import
BrewQuiver refuses, see `test/beerjson.jl`).

The probe `session` holds a quiver between calls, as a GUI does: its entries in `probes.jl`
(`session_load`, `session_input`, `session_set`, `session_result`) read the parti-gyle of
`examples/fullers_partigyle.jl` from its file of quivers and brew it, replace an arrow and
call `rebrew!`, and read the results, sharing the quiver and its brew. `run.jl` compiles them
as one module and runs a sequence of calls in Node and natively, comparing every result.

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
| `p9(json)` | a digest of the file of quivers written for the quiver of `json`, read and written again as a graphical application saves what it opened |
| `p10(json)` | the original gravity of `:chilled` of the quiver of the file written with the values of the brew, read back |
| `p11(gypsum_g)` | the estimated pH of the mash of the single batch with its water treated: a lot of gypsum and one of lactic acid |
| `p12(gypsum_g)` | the sulfate of that mash, in mg/L, after writing the quiver to the text of its file and reading it back |
| `p13(pale_kg)` | the OG, bitterness, colour and alcohol of the single batch brewed with models that are not the default ones |
| `p14(json)` | a digest of the quiver of the first recipe of the BeerJSON document `json`, imported as a web version does it: the host reads the file as text, `BeerJSON.fromjsontext` reads the document and `Quiver` builds the quiver |
| `p15(json)` | the same recipe calibrated to its brewhouse efficiency and brewed: a digest of the quiver, of that efficiency and of the volume, OG, alcohol, bitterness and colour of `:chilled`, `:fermentor` and `:beer` |
| `p16(json)` | what each lot of that recipe gives to its beer (`contributions`): a digest of the extract, the colour units and the iso-alpha acids of every lot, and of their shares |
| `p17(lib_json, json)` | the same recipe imported with the ingredient library of the document `lib_json`, which completes what its additions do not carry: a digest of the quiver, of the size of the library and of the OG and alcohol of its beer |
