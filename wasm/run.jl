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

# the arguments a probe is run with: one call, or several (`args` a vector of tuples, as the
# probes of the BeerJSON importer are run on each sample document)
_calls_of(p) = p.args isa Vector ? p.args : [p.args]

function probe(p; verbose = true)
    calls = _calls_of(p)
    native = [p.f(a...) for a in calls]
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
    callsfile = joinpath(BUILD, p.name * ".args.json")
    write(callsfile, BrewQuiver.JSON.json(Dict("calls" => [Any[p.name, a...] for a in calls])))
    out = read(`node $(joinpath(@__DIR__, "run.mjs")) $file calls $callsfile`, String)
    wasm = [x === nothing ? NaN : Float64(x) for x in BrewQuiver.JSON.parse(out)["results"]]
    ok = all(wasm .=== native)
    shown = length(calls) == 1 ? "native $(native[1]), wasm $(wasm[1])" :
            "$(length(calls)) calls" * (ok ? "" : " differing at $(findall(.!(wasm .=== native)))")
    println("$(p.name): compiled in $t s, $(length(bytes)) bytes; ", shown,
            ok ? ", identical" : ", DIFFERENT", ok && p.gap ? " (no longer a gap: set gap = false)" : "")
    return (name = p.name, ok)
end

# the arguments of the compiled entry: JavaScript passes strings as host references
_js_types(types) = map(T -> T === String ? WasmTarget.WasmExternRef : T, types)

# the session's module: compiled with all its entries, and a sequence of calls as a GUI makes
# them (load, read the inputs and the results, change each input and read the results
# again) run in Node and natively, comparing every result
function session_probe()
    json = partigyle_json()
    reads = [Any["session_result", Float64(b), Float64(k)] for b in 1:4 for k in 1:9]
    calls = Vector{Any}[Any["session_load", json]]
    append!(calls, [Any["session_input", Float64(i)] for i in 1:4], reads)
    for (i, v) in ((1, 10.0), (2, 50.0), (3, 20.0), (4, 72.0))
        push!(calls, Any["session_set", Float64(i), v])
        append!(calls, reads)
    end
    native_of = Dict("session_load" => session_load, "session_input" => session_input,
                     "session_set" => session_set, "session_result" => session_result)
    native = [Float64(native_of[c[1]](c[2:end]...)) for c in calls]
    t0 = time()
    bytes = try
        compile_session()
    catch err
        err isa WasmTarget.RejectionError || rethrow()
        err
    end
    t = round(time() - t0; digits = 1)
    if bytes isa WasmTarget.RejectionError
        msg = sprint(showerror, bytes)
        write(joinpath(BUILD, "session.rejection.txt"), msg)
        summary, roots = verifier_errors(msg)
        println("session: rejected after $t s: $summary")
        foreach(r -> println("  ", first(r, 300)), roots)
        return (name = "session", ok = false)
    end
    file = joinpath(BUILD, "session.wasm")
    write(file, bytes)
    callsfile = joinpath(BUILD, "session.calls.json")
    write(callsfile, BrewQuiver.JSON.json(Dict("calls" => calls)))
    out = read(`node $(joinpath(@__DIR__, "run.mjs")) $file calls $callsfile`, String)
    wasm = [x === nothing ? NaN : Float64(x) for x in BrewQuiver.JSON.parse(out)["results"]]
    ok = isequal(wasm, native)
    println("session: compiled in $t s, $(length(bytes)) bytes; $(length(calls)) calls",
            ok ? ", identical" : ", DIFFERENT at $(findall(.!isequal.(wasm, native)))")
    return (name = "session", ok)
end

names = isempty(ARGS) ? [[p.name for p in PROBES]; "session"] : ARGS
results = [probe(p) for p in PROBES if p.name in names]
"session" in names && push!(results, session_probe())
all(r -> r.ok, results) || exit(1)
