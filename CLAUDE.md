# BrewQuiver.jl

A brewing engine in Julia: a brew is a quiver, a directed acyclic graph whose nodes are the
contents of vessels (`Contents`) and whose arrows are the processes between them. It
builds on [BrewingFormulas.jl](https://github.com/JuliaBrewing/BrewingFormulas.jl) (the
formulas), [UnitfulBrewing.jl](https://github.com/JuliaBrewing/UnitfulBrewing.jl) (the
units) and [BeerJSON.jl](https://github.com/JuliaBrewing/BeerJSON.jl) (reading and writing
recipes). The GUI is a separate package, BrewQuiverApp.jl; this package stays the engine.

Read [CONTRIBUTING.md](CONTRIBUTING.md) before changing code: it has the conventions and
the rules for code that compiles to WebAssembly. In short:

- Quantities in the API are Unitful quantities. Docstrings are prose.
- A formula goes in BrewingFormulas.jl, with the source it comes from. Never guess a
  number: each one has a reference. If a formula or a value is missing there, add it there
  first (or ask), rather than writing it inline here.
- Tests go in `test/runtests.jl` (`test/beerjson.jl` for BeerJSON):
  `julia --project -e 'using Pkg; Pkg.test()'`.
- A change of behaviour is documented in `README.md` and in `docs/src`, in the same change.
- Examples in `examples/` back the tutorials; keep them running.

## WebAssembly

The brewing path compiles to WebAssembly with WasmTarget.jl, for the GUI in the browser.
A function on that path follows the rules in CONTRIBUTING.md ("WebAssembly"): no calls on
values of abstract types outside the closed sets of `src/closed.jl`, no `Any`, concrete
return types, no logging or regex. A function a GUI will call gets a probe in
`wasm/probes.jl`, checked against native Julia by `wasm/run.jl` (see `wasm/README.md`):

```bash
julia --project=wasm -e 'using Pkg; Pkg.instantiate()'
julia --project=wasm wasm/run.jl            # all the probes, or name some: p2 session
```

Compiling a probe takes minutes, so run only the probes a change touches while working, and
let CI run them all.

## Versions and releases

After a release (a tag `v0.0.x`), the first change to the package bumps the version: its
pull request sets `version = "0.0.(x+1)"` in `Project.toml`. Later changes, fixes included,
keep that version until the maintainer tags it. Never bump otherwise, and never move to
`0.1.0`: that is the maintainer's decision. Don't add `.wasm` files or other build output to
the repository.

## Changes

Work on a branch and open a pull request against `main`; the maintainer merges it.
