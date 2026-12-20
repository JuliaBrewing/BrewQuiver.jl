# Compiles the probes of probes.jl to WebAssembly with WasmTarget.jl, runs them in Node and
# compares them with native Julia. Run with `julia --project=wasm wasm/run.jl [names...]`
# from the package folder; it exits with an error if a probe does not compile or differs.

using WasmTarget
include("probes.jl")

const BUILD = joinpath(@__DIR__, "build")
mkpath(BUILD)

# the verifier errors of a rejection: the summary line (errors and root sites) and the root
# errors (not cascading), with their first line
function verifier_errors(msg)
    summary = match(r"TrimVerifier summary: [^\n]*", msg)
    roots = [m.match for m in eachmatch(r"Verifier error #\d+[^\n]*", msg)
             if !occursin("(cascading", m.match) && !occursin("(same root site", m.match)]
    return summary === nothing ? "" : summary.match, roots
end

function probe(p; verbose = true)
    native = p.f(p.args...)
    t0 = time()
    bytes = try
        WasmTarget.compile([WasmTarget.Entry(something(p.js, p.f), _js_types(p.types); name = p.name)];
                           config = WasmTarget.Config(exception_mode = :control))
    catch err
        err isa WasmTarget.RejectionError || rethrow()
        err
    end
    t = round(time() - t0; digits = 1)
    if bytes isa WasmTarget.RejectionError
        msg = sprint(showerror, bytes)
        write(joinpath(BUILD, p.name * ".rejection.txt"), msg)
        summary, roots = verifier_errors(msg)
        println("$(p.name): rejected after $t s: $summary", p.gap ? " (a known gap)" : "")
        verbose && foreach(r -> println("  ", first(r, 300)), roots)
        return (name = p.name, ok = p.gap)
    end
    file = joinpath(BUILD, p.name * ".wasm")
    write(file, bytes)
    argsfile = joinpath(BUILD, p.name * ".args.json")
    write(argsfile, "[" * join((a isa String ? _json_string(a) : repr(a) for a in p.args), ",") * "]")
    out = read(`node $(joinpath(@__DIR__, "run.mjs")) $file $(p.name) $argsfile`, String)
    wasm = parse(Float64, match(r"\"result\":([^}]*)", out).captures[1])
    ok = wasm === native
    println("$(p.name): compiled in $t s, $(length(bytes)) bytes; native $native, wasm $wasm",
            ok ? ", identical" : ", DIFFERENT", ok && p.gap ? " (no longer a gap: set gap = false)" : "")
    return (name = p.name, ok)
end

# a String as a JSON string
_json_string(s) = BrewQuiver.JSON.json(s)

# the arguments of the compiled entry: JavaScript passes strings as host references
_js_types(types) = map(T -> T === String ? WasmTarget.WasmExternRef : T, types)

names = isempty(ARGS) ? [p.name for p in PROBES] : ARGS
results = [probe(p) for p in PROBES if p.name in names]
all(r -> r.ok, results) || exit(1)
