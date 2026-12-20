# Loaded with WasmTarget.jl: replaces, in the WebAssembly build only, the native fallbacks
# that go through dynamic dispatch, which WebAssembly can't compile, by errors. The native
# methods are untouched. See "WebAssembly" in CONTRIBUTING.md.
module BrewQuiverWasmTargetExt

using BrewQuiver, WasmTarget

WasmTarget.@wasm_overlay function BrewQuiver._on_other(f, x)
    @inline
    error("the WebAssembly build of BrewQuiver knows only the types it defines")
end

end
