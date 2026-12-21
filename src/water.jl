# Water chemistry of liquids and mashes: the profile of the water of a liquid, its residual
# alkalinity, and an estimate of the pH of a mash (with BrewingFormulas).

"""
    profile(liquid), profile(contents)

The [`WaterProfile`](@ref) of the liquid: the concentrations of its minerals in its volume,
with the alkalinity as bicarbonate (negative if acids took more than the alkalinity).
"""
function profile(l::Liquid)
    v = uconvert(u"L", volume(l))
    iszero(v) && return WaterProfile()
    m = l.minerals
    return WaterProfile(m.calcium / v, m.magnesium / v, m.sodium / v, m.chloride / v,
                        m.sulfate / v, m.alkalinity * _HCO3_PER_ALK / v)
end
profile(c::Contents) = profile(c.liquid)

"""
    residual_alkalinity(liquid), residual_alkalinity(contents)

Kolbach's residual alkalinity of the water of the liquid, in mg/L as CaCO₃ (see
BrewingFormulas' `residual_alkalinity`), from its minerals and volume.
"""
function BrewingFormulas.residual_alkalinity(l::Liquid)
    v = uconvert(u"L", volume(l))
    iszero(v) && return 0.0u"mg/L"
    p = profile(l)
    return residual_alkalinity(l.minerals.alkalinity / v, p.calcium, p.magnesium)
end
BrewingFormulas.residual_alkalinity(c::Contents) = residual_alkalinity(c.liquid)

# grains darker than this need their distilled water pH for a meaningful estimate
const _DARK = 8.0u"SRM"

"""
    mash_ph(contents)

An estimate of the pH of a mash with the `contents` of a node before its mash rest (the
grain and the water, with the salts and acids added to it), by the balance of charges of
BrewingFormulas' `mash_ph`: the distilled water pH and buffering of each grain (see
[`Fermentable`](@ref); pale base malt by default), and the residual alkalinity and volume of
the liquid. Grains darker than 8 SRM without a distilled water pH are taken as base malt,
with a warning, since crystal and roasted malts lower the pH much more.

```julia
res = brew(q)
mash_ph(res[:mash])
```
"""
function BrewingFormulas.mash_ph(c::Contents)
    grains, unknown = _Grain[], String[]
    for s in c.solids
        s isa Addition{Fermentable, KgQ} || continue
        i = s.ingredient
        soluble(i) && continue
        push!(grains, _Grain(s.amount, i.di_ph, i.buffering))
        i.di_ph === nothing && i.color > _DARK && !(i.name in unknown) && push!(unknown, i.name)
    end
    isempty(grains) && throw(ArgumentError(
        "there is no grain to mash in these contents: take a node before its mash rest"))
    isempty(unknown) || _warn(() -> "the distilled water pH of $(join(repr.(unknown), ", ")) is " *
                                    "not known: taken as pale base malt, which overestimates the mash pH")
    return mash_ph(grains, uconvert(u"L", volume(c)), residual_alkalinity(c); acids = ())
end

# a grain of the mash, as BrewingFormulas' `mash_ph` reads it
struct _Grain
    mass::KgQ
    di_ph::Union{Nothing, Float64}
    buffering::Union{Nothing, Float64}
end
