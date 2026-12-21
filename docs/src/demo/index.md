# Try it in your browser

The parti-gyle of the tutorial [A parti-gyle](../tutorials/partigyle.md), brewed here by
BrewQuiver compiled to WebAssembly: two mashes drained three times into three coppers, the
three fermented worts blended into four beers. Change a blend or the attenuation of the
second fermentation: [`rebrew!`](@ref) brews again only the nodes downstream of the change,
and the beers it recomputed are marked.

```@raw html
<style>
  #demo-inputs { display: grid; grid-template-columns: auto 6em; gap: 0.4em 1em; align-items: center; max-width: 34em; }
  #demo-inputs input { width: 100%; }
  #demo-beers td, #demo-beers th { text-align: right; }
  #demo-beers td:first-child, #demo-beers th:first-child { text-align: left; }
  #demo-beers tr.recomputed td { background: rgba(255, 200, 0, 0.18); font-weight: 600; }
  #demo-beers .swatch { display: inline-block; width: 1.1em; height: 1.1em; border: 1px solid #8888;
                        border-radius: 3px; vertical-align: middle; margin-right: 0.4em; }
  #status { min-height: 1.5em; font-style: italic; }
</style>

<div id="demo-inputs">
  <label for="input1">Share of the first gyle in the ESB (%)</label>
  <input id="input1" type="number" min="0" max="50" step="1" disabled>
  <label for="input2">Share of the second gyle in the ESB (%)</label>
  <input id="input2" type="number" min="0" max="100" step="1" disabled>
  <label for="input3">Share of the third gyle in the pale ale (%)</label>
  <input id="input3" type="number" min="0" max="100" step="1" disabled>
  <label for="input4">Attenuation of the second fermentation (%)</label>
  <input id="input4" type="number" min="50" max="90" step="1" disabled>
</div>

<table id="demo-beers">
  <thead>
    <tr><th>Beer</th><th>Volume</th><th>OG</th><th>ABV</th><th>IBU</th><th>Color (SRM)</th></tr>
  </thead>
  <tbody>
    <tr id="beer1"><td>Barley wine</td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="swatch"></span><span class="value"></span></td></tr>
    <tr id="beer2"><td>ESB</td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="swatch"></span><span class="value"></span></td></tr>
    <tr id="beer3"><td>Pale ale</td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="swatch"></span><span class="value"></span></td></tr>
    <tr id="beer4"><td>Bitter</td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="value"></span></td><td><span class="swatch"></span><span class="value"></span></td></tr>
  </tbody>
</table>

<p id="status">Loading BrewQuiver…</p>

<script src="demo.js"></script>
```

The numbers come from BrewQuiver compiled to WebAssembly, computed locally in your browser:
nothing is sent to a server. The quiver is the one built by `examples/fullers_partigyle.jl`,
read from its file of quivers (see [Files of quivers](../guide/files.md)), with the
attenuation of 80% the tutorial gives the second fermentation. The page is a check that the
WebAssembly build runs in browsers, and an example; the probes in `wasm/` compare each of
its functions with native Julia (see "WebAssembly" in `CONTRIBUTING.md`).
