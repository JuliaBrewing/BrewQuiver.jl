# Loaded with WasmTarget.jl: replaces, in the WebAssembly build only, what WebAssembly can't
# compile. The native methods are untouched. See "WebAssembly" in CONTRIBUTING.md.
module BrewQuiverWasmTargetExt

using BrewQuiver, WasmTarget

# the fallback of the closed sets of types (src/closed.jl), which goes through dynamic
# dispatch natively; inlined, so that no call of the native method is left
WasmTarget.@wasm_overlay function BrewQuiver._on_other(f, x)
    @inline
    error("the WebAssembly build of BrewQuiver knows only the types it defines")
end

# the errors with a text that prints values
WasmTarget.@wasm_overlay function BrewQuiver._fail(message)
    @inline
    throw(ArgumentError("an argument is not valid (the WebAssembly build has no text for it)"))
end

# the trial steps of `solve!` that don't brew: natively, an `ArgumentError` rejects the step
# and other errors are thrown; this build can't read the error caught, so any error rejects
# the step
WasmTarget.@wasm_overlay function BrewQuiver._try_residuals(q, hs, x, ts, goals, scale, models)
    try
        return BrewQuiver._residuals(q, hs, x, ts, goals, scale, models)
    catch
        return nothing
    end
end

# warnings and notes, which go through logging natively
WasmTarget.@wasm_overlay BrewQuiver._warn(message) = nothing
WasmTarget.@wasm_overlay BrewQuiver._info(message) = nothing

# the records of an ingredient library, which it holds behind their abstract type, by name:
# reading one is a lookup by the type of a value at run time, so a quiver is built from a
# recipe without a library here
WasmTarget.@wasm_overlay function BrewQuiver._library_record(lib, T, name)
    @inline
    throw(ArgumentError("the WebAssembly build of BrewQuiver builds the quiver of a recipe " *
                        "without an ingredient library"))
end

# the mash pH written to a file of quivers: natively, the warning of `mash_ph` about a
# grain with no distilled water pH is silenced with a logger, which this build has not (it
# has no logging, and `_warn` is already silent here)
WasmTarget.@wasm_overlay function BrewQuiver._quiet_mash_ph(c)
    @inline
    BrewQuiver._mash_ph(c)
end

end
