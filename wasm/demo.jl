# Builds the demo of the documentation (docs/src/demo): the file of quivers of the parti-gyle,
# made by examples/fullers_partigyle.jl, and the demo's module, compiled from the entries of
# probes.jl (which run.jl checks against native Julia). Run with
# `julia --project=wasm wasm/demo.jl docs/src/demo` from the package folder.

using WasmTarget
include("probes.jl")

out = isempty(ARGS) ? joinpath(@__DIR__, "..", "docs", "src", "demo") : ARGS[1]
mkpath(out)
write(joinpath(out, "partigyle.quiver.json"), demo_json())
t0 = time()
bytes = compile_demo()
write(joinpath(out, "partigyle.wasm"), bytes)
println("demo: compiled in ", round(time() - t0; digits = 1), " s, ", length(bytes), " bytes, in ", out)
