// The demo of BrewQuiver in the browser: loads the parti-gyle of examples/fullers_partigyle.jl
// into BrewQuiver compiled to WebAssembly (wasm/demo.jl), and shows its four beers. The
// computing is in the module's entries (demo_load, demo_input, demo_set, demo_result, in
// wasm/probes.jl); this file reads the inputs, calls them and writes the results.

// Dart's helper module for the strings of the module (WasmGC arrays), instantiated with the
// JavaScript string builtins: the same as wasm/run.mjs, which runs the module in Node
const HELPER = "AGFzbQEAAAABOQledwFeeAFebwFgA2MAf38BZG9gA29jAH8Bf2ADZAF/fwFkb2ADZAB/fwFkb2ADb2QAfwBgAAFkAgJHAg53YXNtOmpzLXN0cmluZxFmcm9tQ2hhckNvZGVBcnJheQADDndhc206anMtc3RyaW5nEWludG9DaGFyQ29kZUFycmF5AAQDBQQFBgcIB2AEFHN0cmluZ0Zyb21Bc2NpaUJ5dGVzAAIXc3RyaW5nRnJvbUNoYXJDb2RlQXJyYXkAAxVzdHJpbmdUb0NoYXJDb2RlQXJyYXkABBNlbXB0eUV4dGVyblJlZkFycmF5AAUKagRGAgF/AWQAIAIhA0EAIAL7BgAhBAJAA0AgA0F/aiEDIANBAEgNASAEIAMgACADIAFq+w0B+w4ADAALAAsgBEEAIAT7DxAACw0AIAAgASABIAJqEAALCwAgACABIAIQARoLBwBBAPsHAgs=";
const BUILTINS = { builtins: ["js-string"], importedStringConstants: "" };

// a module with one struct type: valid only where WebAssembly GC is supported
const GC_PROBE = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0, 1, 3, 1, 95, 0]);

const $ = (id) => document.getElementById(id);

// the host functions the module may import from WasmTarget's runtime (a stack trace for its
// errors, the console, and the strings), or null where the browser lacks what they need
function hostFunctions() {
    if (!WebAssembly.validate(GC_PROBE)) return null;
    let helper;
    try {   // without the string builtins, its imports of "wasm:js-string" are missing
        const bytes = Uint8Array.from(atob(HELPER), (c) => c.charCodeAt(0));
        helper = new WebAssembly.Instance(new WebAssembly.Module(bytes, BUILTINS), {});
    } catch (e) {
        return null;
    }
    return {
        stackTraceGetCurrent: () => new Error().stack,
        stackTraceToString: (t) => String(t),
        stringFromAsciiBytes: (a, s, l) => helper.exports.stringFromAsciiBytes(a, s, l),
        stringFromCharCodeArray: (a, s, l) => helper.exports.stringFromCharCodeArray(a, s, l),
        print: (l) => console.error(String(l)),
    };
}

let demo;   // the exports of the module

// the four beers (rows, in the order of DEMO_BEERS) and their quantities (columns): the
// index of the quantity in demo_result and its digits, as in the parti-gyle tutorial
const COLUMNS = [[1, 0, " L"], [2, 3, ""], [3, 1, " %"], [4, 0, ""], [5, 1, ""]];

function showResults() {
    for (let b = 1; b <= 4; b++) {
        const row = $("beer" + b);
        COLUMNS.forEach(([k, digits, unit], j) => {
            row.cells[j + 1].querySelector(".value").textContent =
                demo.demo_result(b, k).toFixed(digits) + unit;
        });
        const [r, g, bl] = [7, 8, 9].map((k) => demo.demo_result(b, k));
        row.querySelector(".swatch").style.background = `rgb(${r}, ${g}, ${bl})`;
        row.classList.toggle("recomputed", demo.demo_result(b, 6) === 1);
    }
}

// a change of the input `i`: set it, brew again what depends on it, and show the results
function change(i) {
    const input = $("input" + i);
    const value = Number(input.value);
    if (!(value >= Number(input.min) && value <= Number(input.max))) {
        $("status").textContent = `Give a value between ${input.min} and ${input.max}.`;
        return;
    }
    const t0 = performance.now();
    const n = demo.demo_set(i, value);
    showResults();
    const ms = performance.now() - t0;
    $("status").textContent = `Brewed again ${n} nodes, the changed one and those downstream, in ` +
        (ms < 1 ? "under 1 ms" : `${ms.toFixed(0)} ms`) + "; the beers marked are those recomputed.";
}

async function start() {
    const dart = hostFunctions();
    if (dart === null) {
        $("status").textContent = "This page needs WebAssembly GC and the JavaScript string " +
            "builtins of WebAssembly: a recent Chrome or Edge (130 or later) or Firefox " +
            "(134 or later).";
        return;
    }
    const t0 = performance.now();
    let instance;
    try {
        const [wasm, json] = await Promise.all([
            fetch("partigyle.wasm").then((r) => { if (!r.ok) throw r.status; return r.arrayBuffer(); }),
            fetch("partigyle.quiver.json").then((r) => { if (!r.ok) throw r.status; return r.text(); }),
        ]);
        ({ instance } = await WebAssembly.instantiate(wasm, { dart }, BUILTINS));
        demo = instance.exports;
        demo.demo_load(json);
    } catch (e) {
        console.error(e);
        $("status").textContent = "The demo could not be loaded: its module is built with the " +
            "documentation (see wasm/demo.jl).";
        return;
    }
    for (let i = 1; i <= 4; i++) {
        const input = $("input" + i);
        input.value = demo.demo_input(i);
        input.disabled = false;
        input.addEventListener("change", () => change(i));
    }
    showResults();
    const ms = (performance.now() - t0).toFixed(0);
    $("status").textContent = `Loaded and brewed in ${ms} ms. Change an input to brew again.`;
}

start();
