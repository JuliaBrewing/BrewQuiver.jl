// Runs an export of a .wasm module built by run.jl: node run.mjs file.wasm name args.json, or
// a sequence of calls of its exports: node run.mjs file.wasm calls calls.json
// The arguments are numbers or strings (passed as JS strings, with the js-string builtins).
import fs from "node:fs";

const [file, name, argsFile] = process.argv.slice(2);
const args = JSON.parse(fs.readFileSync(argsFile, "utf8"));
const bytes = fs.readFileSync(file);
// the host functions a module may import from WasmTarget's standalone runtime (a stack trace
// for its errors, the console)
// (the strings of the module are WasmGC arrays, which JavaScript can't read: the embedder's
// string functions call Dart's standalone array helper, a small module instantiated with the
// JS string builtins, as WasmTarget's own test runner does)
const helper = new WebAssembly.Instance(new WebAssembly.Module(Buffer.from(
    "AGFzbQEAAAABOQledwFeeAFebwFgA2MAf38BZG9gA29jAH8Bf2ADZAF/fwFkb2ADZAB/fwFkb2ADb2QAfwBgAAFkAgJHAg53YXNtOmpzLXN0cmluZxFmcm9tQ2hhckNvZGVBcnJheQADDndhc206anMtc3RyaW5nEWludG9DaGFyQ29kZUFycmF5AAQDBQQFBgcIB2AEFHN0cmluZ0Zyb21Bc2NpaUJ5dGVzAAIXc3RyaW5nRnJvbUNoYXJDb2RlQXJyYXkAAxVzdHJpbmdUb0NoYXJDb2RlQXJyYXkABBNlbXB0eUV4dGVyblJlZkFycmF5AAUKagRGAgF/AWQAIAIhA0EAIAL7BgAhBAJAA0AgA0F/aiEDIANBAEgNASAEIAMgACADIAFq+w0B+w4ADAALAAsgBEEAIAT7DxAACw0AIAAgASABIAJqEAALCwAgACABIAIQARoLBwBBAPsHAgs=", "base64"), { builtins: ["js-string"] }), {});
const dart = {
    stackTraceGetCurrent: () => new Error().stack,
    stackTraceToString: (t) => String(t),
    stringFromAsciiBytes: (a, s, l) => helper.exports.stringFromAsciiBytes(a, s, l),
    stringFromCharCodeArray: (a, s, l) => helper.exports.stringFromCharCodeArray(a, s, l),
    print: (l) => console.error(String(l)),
};
const { instance } = await WebAssembly.instantiate(bytes, { dart },
    { builtins: ["js-string"], importedStringConstants: "" });
if (name === "calls") {                 // a sequence of calls: [[name, args...], ...]
    const results = args.calls.map(([f, ...a]) => instance.exports[f](...a));
    console.log(JSON.stringify({ results }));
} else {
    const result = instance.exports[name](...args);
    console.log(JSON.stringify({ result }));
}
