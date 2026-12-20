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

# warnings, which go through logging natively
WasmTarget.@wasm_overlay BrewQuiver._warn(message) = nothing

end
