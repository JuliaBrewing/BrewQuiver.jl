// Runs an export of a .wasm module built by run.jl: node run.mjs file.wasm name args.json
// The arguments are numbers or strings (passed as JS strings, with the js-string builtins).
import fs from "node:fs";

const [file, name, argsFile] = process.argv.slice(2);
const args = JSON.parse(fs.readFileSync(argsFile, "utf8"));
const bytes = fs.readFileSync(file);
const { instance } = await WebAssembly.instantiate(bytes, {},
    { builtins: ["js-string"], importedStringConstants: "" });
const result = instance.exports[name](...args);
console.log(JSON.stringify({ result }));
