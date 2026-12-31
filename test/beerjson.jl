# BeerJSON interoperability, with the sample documents of BeerJSON.jl

using BeerJSON: BeerJSON, readjson, BeerJSONParser, CultureInformation, quantity
using Logging: NullLogger, with_logger

const SAMPLES = joinpath(pkgdir(BeerJSON), "test", "samples")
document(path...) = readjson(BeerJSONParser, joinpath(SAMPLES, path...)).beerjson
sample_recipe(path...) = only(document(path...).recipes)
quietly(f) = with_logger(f, NullLogger())

@testset "BeerJSON" begin

@testset "Ingredients" begin
    kolsh = sample_recipe("converted", "Kolsh.json")
    f = Fermentable(kolsh.ingredients.fermentable_additions[1])
    @test f.name == "Pilsner (2 Row) Ger" && f.kind === :grain
    potential = quantity(kolsh.ingredients.fermentable_additions[1].yield.potential)
    @test f.yield ≈ ustrip(u"percent", yield_from_potential(potential)) / 100
    @test f.color ≈ uconvert(u"SRM", 2.0u"°L")
    @test f.moisture == 0.04
    @test Fermentable(kolsh.ingredients.fermentable_additions[1]; moisture = 0).moisture == 0

    generic = sample_recipe("generic", "recipes.json")
    @test Fermentable(generic.ingredients.fermentable_additions[1]).yield ≈ 0.78   # fine grind

    # potentials such as 1038 sg are read as 1.038 sg
    saison = sample_recipe("real", "BrettDosedKegsSaison.json")
    @test_logs (:warn, r"reading the potential 1038.0 sg as 1.038 sg") Fermentable(
        saison.ingredients.fermentable_additions[1])

    honey = quietly(() -> Fermentable(sample_recipe("real", "MedievalAle.json").ingredients.fermentable_additions[1]))
    @test honey.kind === :honey && honey.moisture == 0

    h = Hop(kolsh.ingredients.hop_additions[1])
    @test h.name == "Hallertauer" && h.alpha ≈ 0.048 && h.form === :pellet
    @test Hop(saison.ingredients.hop_additions[1]).form === :pellet           # no form given
    @test Hop(kolsh.ingredients.hop_additions[1]; form = :leaf).form === :leaf

    @test Culture(kolsh.ingredients.culture_additions[1]).attenuation ≈ 0.75
    nameless = generic.ingredients.culture_additions[1]                       # no attenuation
    @test_throws ArgumentError Culture(nameless)
    @test Culture(nameless; attenuation = 70u"percent").attenuation ≈ 0.7
    info = CultureInformation{Int64, Float64}(name = "US-05", type = "ale", form = "dry",
        attenuation_range = (minimum = (unit = "%", value = 78), maximum = (unit = "%", value = 82)))
    @test Culture(info).attenuation ≈ 0.8
end

@testset "Quiver of a recipe" begin
    r = sample_recipe("converted", "Kolsh.json")
    q = quietly(() -> Quiver(r))
    res = brew(q)

    # the brew's own line: the recipe's name, its author with its coauthor, and its date
    @test brewname(q) == r.name
    @test brewauthor(q) == "BIABrewer.info, Designed by Lloyd Powell"
    @test brewdate(q) == r.created

    # one lot per ingredient, with a transfer per addition
    @test haskey(q, :pilsner_2_row_ger) && haskey(q, :vienna_malt) && haskey(q, :hallertauer)
    @test length(q[:hallertauer => :kettle]) == 2
    @test [a.timing for a in q[:hallertauer => :kettle]] ==
          [Remaining(60u"minute"), Remaining(20u"minute")]
    @test only(solids(q[:hallertauer].initial)).amount ≈ (33.2677 + 16.6339) * u"g" rtol = 1e-4

    # the mash steps: the saccharification and the mash out, then a batch sparge
    @test vessels(q)[:mashtun] == [:mash, :mash_1, :mash_2, :grain_bed_1]
    @test q[:mash => :mash_1][1].temperature ≈ uconvert(u"°C", 150u"°F") rtol = 1e-3
    @test q[:mash_1 => :mash_2][1].temperature ≈ uconvert(u"°C", 168u"°F") rtol = 1e-3
    @test volume(q[:strike_water].initial) ≈ 33.0188u"L" rtol = 1e-4
    @test vessels(q)[:kettle] == [:kettle, :wort, :chilled]
    @test conserved(res, q)

    # the batch size reaches the fermentor
    @test volume(res[:fermentor]) ≈ quantity(r.batch_size) rtol = 1e-6
    @test apparent_attenuation(res[:beer]) ≈ 75u"percent"

    # a recipe without sparge water: a batch sparge for the pre-boil volume, an evaporation
    # rate and a kettle loss for the batch size
    for file in (("converted", "Londonpride.json"), ("converted", "RRSummerBitter.json"),
                 ("real", "CheaterHops.json"), ("generic", "recipes.json"))
        r = sample_recipe(file...)
        q = quietly(() -> Quiver(r))
        res = brew(q)
        @test volume(res[:kettle]) ≈ quantity(r.boil.pre_boil_size) rtol = 1e-6
        @test volume(res[:fermentor]) ≈ quantity(r.batch_size) rtol = 1e-6
        @test conserved(res, q)

        # with the brewhouse efficiency of the recipe
        q = quietly(() -> Quiver(r; calibration = BrewhouseEfficiency()))
        res = brew(q)
        @test brewhouse_efficiency(res, q) ≈ ustrip(quantity(r.efficiency.brewhouse)) / 100 rtol = 1e-6
        @test volume(res[:fermentor]) ≈ quantity(r.batch_size) rtol = 1e-6
        @test conserved(res, q)
    end

    # the gravities of the recipes that give them
    for (file, og) in ((("real", "BrettDosedKegsSaison.json"), 1.046u"sg"),
                       (("real", "MedievalAle.json"), 1.059u"sg"))
        r = sample_recipe(file...)
        res = brew(quietly(() -> Quiver(r; calibration = BrewhouseEfficiency())))
        @test gravity(res[:fermentor]) ≈ og atol = 6e-3u"sg"
    end

    # the cultures take the attenuation of the original and final gravities of the recipe
    saison = sample_recipe("real", "BrettDosedKegsSaison.json")
    res = brew(quietly(() -> Quiver(saison)))
    @test apparent_attenuation(res[:beer]) ≈ apparent_attenuation(1.046u"sg", 1.010u"sg")

    # an ingredient library completes what the additions do not carry: the form of a hop
    # added without one, which the recipe itself takes as pellets (the saison's EKG)
    leaf = Library()
    push!(leaf, Hop("EKG"; alpha = 5u"percent", form = :leaf))
    @test only(solids(quietly(() -> Quiver(saison))[:ekg].initial)).ingredient.form === :pellet
    with_leaf = quietly(() -> Quiver(saison; library = leaf))
    @test only(solids(with_leaf[:ekg].initial)).ingredient.form === :leaf
    @test ibu(brew(with_leaf)[:beer]) < ibu(res[:beer])             # leaf hops are less bitter
    # a library read from the text of a document completes it the same way
    text = read(writejson(tempname() * ".json", leaf), String)
    from_text = quietly(() -> Quiver(saison;
                                     library = Library(BeerJSON.fromjsontext(BeerJSONParser, text))))
    @test only(solids(from_text[:ekg].initial)).ingredient.form === :leaf

    # dry hops given as boil additions longer than the boil
    punk = sample_recipe("converted", "punk-ipa-2010-current.json")
    q = @test_logs (:warn, r"cultures without attenuation") (:warn, r"Chinook.*dry hop") match_mode = :any Quiver(punk)
    res = brew(q)
    dry = [s for s in solids(res[:fermentor]) if s isa Addition{Hop}]
    @test length(dry) == 6 && all(s -> s.timing == Remaining(10080u"minute"), dry)
    @test any(s -> s isa Addition{Hop} && s.timing == Remaining(0u"minute"), solids(res[:kettle]))
end

@testset "Timings" begin
    # BeerJSON (format 3.0): in the boil, `time` counts back from the end of the boil; in
    # the mash, the fermentation and the packaging, forward from the start of the step
    T = BeerJSON.TimingType{Int64, Float64}
    t(; kwargs...) = T(; kwargs...)
    min(v) = (unit = "min", value = v)
    @test BrewQuiver._timing(t(time = min(10), use = "add_to_boil"), :boil) == Remaining(10u"minute")
    @test BrewQuiver._timing(t(duration = min(20), use = "add_to_boil"), :boil) ==
          BrewQuiver._Steep(20u"minute")                              # in the hop stand
    @test BrewQuiver._timing(t(time = min(0), duration = min(20), use = "add_to_boil"), :boil) ==
          BrewQuiver._Steep(20u"minute")
    @test BrewQuiver._timing(t(time = (unit = "day", value = 2), use = "add_to_fermentation"),
                             :fermentation) == At(2u"d")
    @test BrewQuiver._timing(t(duration = (unit = "day", value = 3), use = "add_to_fermentation"),
                             :fermentation) == Remaining(3u"d")
    @test BrewQuiver._timing(t(time = min(5), duration = min(20), use = "add_to_mash"), :mash) ==
          At(5u"minute")
    @test BrewQuiver._timing(t(use = "add_to_boil"), :boil) === nothing
    @test BrewQuiver._timing(nothing, :boil) === nothing

    # a dry hop added 2 days into the fermentation
    q = quietly(() -> Quiver(sample_recipe("generic", "recipes.json")))
    @test only(q[:citra => :fermentor]).timing == At(2u"d")

    # dry hops added 3 days into the fermentation, and hops in the package without timing
    q = quietly(() -> Quiver(sample_recipe("real", "CheaterHops.json")))
    @test only(q[:mosaic => :fermentor]).timing == At(3u"d")
    @test only(q[:mosaic => :packaging]).timing === nothing
    @test [a.timing for a in q[:columbus => :kettle]] ==
          [Remaining(15u"minute"), Remaining(30u"minute")]
    res = brew(q)
    @test any(s -> s isa Addition{Hop} && s.timing == At(3u"d"), solids(res[:fermentor]))
    @test conserved(res, q)
end

@testset "Step mashes, decoctions and stands" begin
    base = sample_recipe("converted", "Kolsh.json")
    C(T) = (unit = "C", value = T)
    min(t) = (unit = "min", value = t)
    step(name, type, T, t; kw...) = BeerJSON.MashStepType{Int64, Float64}(;
        name, type, step_temperature = C(T), step_time = min(t), kw...)
    mash(steps...) = BeerJSON.MashProcedureType{Int64, Float64}(name = "Mash",
        grain_temperature = C(20), mash_steps = collect(steps))
    malt = sum(quantity(a.amount) for a in base.ingredients.fermentable_additions)

    # an infusion without amount: the water that raises the mash to its temperature
    r = BeerJSON.setfields(base; mash = mash(step("Protein", "infusion", 50, 20; amount = (unit = "l", value = 15)),
                                             step("Sacch", "infusion", 66, 60; infuse_temperature = C(95))))
    q = quietly(() -> Quiver(r))
    @test volume(q[:infusion_2].initial) ≈ infusion_volume(50u"°C", 66u"°C", 15u"L", malt;
                                                           infusion_temperature = 95u"°C")
    @test temperature(liquid(q[:infusion_2].initial)) ≈ 95u"°C"
    res = brew(q)
    @test conserved(res, q)
    # the infusion brings the mash to the rest by the mixing, as in the heat balance of
    # `infusion_volume` (which counts the grain at its mass, before its extract dissolved)
    rests = rest_temperatures(res, q)
    @test [r.rest for r in rests] == [50.0u"°C", 66.0u"°C"]
    @test ustrip(u"°C", rests[2].mixed) ≈ 66 atol = 0.3
    @test strike_temperature(rests[1].mixed, 20u"°C", 15u"L", malt) ≈
          temperature(q[:strike_water].initial)
    # the strike water, without an infusion temperature, is at the strike temperature of the
    # first step: the doughing in reaches it
    @test temperature(q[:strike_water].initial) ≈ strike_temperature(50u"°C", 20u"°C", 15u"L", malt)
    @test rests[1].mixed ≈ 50u"°C"
    # for the grain at the temperature of the mash, which the grain lots take
    cold(T) = BeerJSON.setfields(r; mash = BeerJSON.setfields(r.mash; grain_temperature = C(T)))
    q = quietly(() -> Quiver(cold(8)))
    @test temperature(q[:strike_water].initial) ≈ strike_temperature(50u"°C", 8u"°C", 15u"L", malt)
    @test all(temperature(q[l].initial) ≈ 8u"°C" for l in predecessors(q, :mash) if grist(q[l].initial) > 0u"kg")
    @test rest_temperatures(brew(q), q)[1].mixed ≈ 50u"°C"
    # a grain temperature of 0 °C, or not below the first step, is not taken
    for T in (0, 60)
        q = @test_logs (:warn, r"grain temperature") match_mode = :any Quiver(cold(T))
        @test temperature(q[:strike_water].initial) ≈ strike_temperature(50u"°C", 20u"°C", 15u"L", malt)
    end
    # and back: the grain temperature and the strike water of the recipe exported
    q = quietly(() -> Quiver(cold(8)))
    exported = only(recipes(brew(q), q))
    @test BeerJSON.quantity(exported.mash.grain_temperature) ≈ 8u"°C"
    @test BeerJSON.quantity(exported.mash.mash_steps[1].infuse_temperature) ≈
          temperature(q[:strike_water].initial)

    # decoctions: of the fraction reaching the step, and of a given volume for its ramp time
    r = BeerJSON.setfields(base; mash = mash(
        step("Protein", "infusion", 50, 20; amount = (unit = "l", value = 15)),
        step("Sacch", "decoction", 65, 60),
        step("Mash out", "decoction", 76, 10; amount = (unit = "l", value = 8), ramp_time = min(20))))
    q = quietly(() -> Quiver(r))
    @test vessels(q)[:mashtun] == [:mash, :mash_1, :mash_2_in, :mash_2, :mash_3_in, :mash_3, :grain_bed_1]
    @test vessels(q)[:kettle][1:4] == [:decoction_2, :decoction_2_boiled, :decoction_3, :decoction_3_boiled]
    @test only(q[:decoction_2 => :decoction_2_boiled]).time == 15u"minute"
    @test only(q[:decoction_3 => :decoction_3_boiled]).time == 20u"minute"
    res = brew(q)
    # (a little less: the decoction evaporates)
    rests = rest_temperatures(res, q)
    @test [r.node for r in rests] == [:mash, :mash_2_in, :mash_3_in]
    @test temperature(res[:mash_2_in]) == rests[2].mixed
    # the fraction of the heat balance, a little short of the rest: the decoction evaporates
    @test 64 < ustrip(u"°C", rests[2].mixed) < 65
    @test mash_volume(volume(res[:decoction_3]), grist(res[:decoction_3])) ≈ 8u"L" rtol = 0.1
    @test conserved(res, q)
    t = timeline(res, q)
    @test isempty(overlaps(t))
    @test t[:mash_3].ready ≈ 20u"minute" + 15u"minute" + 60u"minute" + 20u"minute" + 10u"minute"
    @test_throws ArgumentError quietly(() -> Quiver(BeerJSON.setfields(base;
        mash = mash(step("Sacch", "decoction", 65, 60)))))

    # the boil steps: a whirlpool, then the chilling; a hop added during the whirlpool
    boil = only(document("real", "boil_whirlpool_chill.json").boil)
    whirlpool_hop = BeerJSON.HopAdditionType{Int64, Float64}(name = "Citra", form = "pellet",
        alpha_acid = (unit = "%", value = 12), amount = (unit = "g", value = 30),
        timing = (use = "add_to_boil", time = min(0), duration = min(10)))
    r = BeerJSON.setfields(base; boil = boil, ingredients = BeerJSON.setfields(base.ingredients;
        hop_additions = [base.ingredients.hop_additions; whirlpool_hop]))
    q = quietly(() -> Quiver(r))
    b = only(q[:kettle => :wort])
    @test b.time == 60u"minute" && b.stand == 20u"minute"
    @test b.stand_temperature ≈ uconvert(u"°C", 180u"°F")
    @test only(q[:wort => :chilled]).time == 25u"minute"
    @test only(q[:citra => :kettle]).timing == At(70u"minute")      # 10 minutes of the stand
    res = brew(q)
    # more bitterness than the same boil without the whirlpool
    plain = BeerJSON.setfields(base; boil = BeerJSON.setfields(boil; boil_steps = nothing))
    @test ibu(res[:wort]) > ibu(brew(quietly(() -> Quiver(plain)))[:wort])
    @test conserved(res, q)

    # exported and imported back: the same stand, chilling, decoctions and beer
    r = BeerJSON.setfields(r; mash = mash(
        step("Protein", "infusion", 50, 20; amount = (unit = "l", value = 15)),
        step("Sacch", "decoction", 65, 60)))
    q = quietly(() -> Quiver(r))
    res = brew(q)
    e = recipe(res, q, :packaging)
    @test isempty(BeerJSON.violations(e))
    @test [x.type.value for x in e.mash.mash_steps] == ["infusion", "decoction", "sparge"]
    @test [x.name for x in e.boil.boil_steps] == ["Boil", "Stand", "Chill"]
    h = only(x for x in e.ingredients.hop_additions if x.name == "Citra")
    @test quantity(h.timing.time) == 0u"minute" && quantity(h.timing.duration) == 10u"minute"
    q2 = quietly(() -> Quiver(e))
    r2 = brew(q2)
    @test only(q2[:kettle => :wort]).stand == 20u"minute"
    @test only(q2[:kettle => :wort]).stand_temperature ≈ only(q[:kettle => :wort]).stand_temperature
    @test only(q2[:wort => :chilled]).time == 25u"minute"
    @test gravity(r2[:fermentor]) ≈ gravity(res[:fermentor]) rtol = 1e-3
    @test ibu(r2[:beer]) ≈ ibu(res[:beer]) rtol = 1e-2
end

@testset "Water" begin
    # a water agent added to the mash, and an acid to the sparge of its mash step
    r = sample_recipe("real", "SpargeAcidification.json")
    q = quietly(() -> Quiver(r))
    @test successors(q, :gypsum) == [:mash] && successors(q, :lactic) == [:grain_bed_1]
    @test isempty(solids(q[:gypsum].initial))
    @test liquid(q[:gypsum].initial).minerals.calcium ≈ ions(Gypsum(), 10u"g", 1u"L").calcium * 1u"L"
    res = brew(q)
    @test 5.0 < quietly(() -> mash_ph(res[:mash])) < 5.7                 # with the gypsum
    @test residual_alkalinity(res[:grain_bed_1]) < 0u"mg/L"              # the acidified sparge
    @test conserved(res, q)

    # the water additions give the profile of the water
    r = sample_recipe("generic", "recipes.json")
    q = quietly(() -> Quiver(r))
    p = profile(q[:strike_water].initial)
    @test p.calcium ≈ 275u"mg/L" && p.bicarbonate ≈ 270u"mg/L" && p.sulfate ≈ 610u"mg/L"
    @test profile(q[:sparge_water_1].initial).calcium ≈ 275u"mg/L"

    # the water agents by name
    @test BrewQuiver._water_agent("Gypsum (CaSO4)").salt isa Gypsum
    @test BrewQuiver._water_agent("Calcium Chloride").salt isa CalciumChloride
    @test BrewQuiver._water_agent("Lactic Acid 80%").acid.strength ≈ 0.8
    @test BrewQuiver._water_agent("Phosphoric acid 85%").acid.density ≈ 1.685u"g/mL"
    @test BrewQuiver._water_agent("Irish moss") === nothing
end

@testset "Equipment" begin
    r = sample_recipe("converted", "RRSummerBitter.json")
    large, small = document("real", "EquipmentSet.json").equipments
    q = quietly(() -> Quiver(r; equipment = large))
    res = brew(q)
    @test volume(leftover(res, :chilled)) ≈ 7.57u"L" rtol = 1e-3     # the kettle loss
    @test volume(res[:kettle]) ≈ quantity(r.boil.pre_boil_size) rtol = 1e-6
    q = quietly(() -> Quiver(r; equipment = small))
    @test equipment(q, :kettle).evaporation ≈ 2.04u"L/hr" rtol = 1e-3
    @test equipment(q, :mashtun).dead_space ≈ 0.95u"L" rtol = 1e-3   # the dead space
    @test equipment(q, :mashtun).capacity ≈ 18.93u"L" rtol = 1e-3
    @test startswith(equipment(q, :kettle).name, "7-9 gallon brewpot")
    res = brew(q)
    @test volume(leftover(res, :grain_bed_1)) ≈ grist(res[:grain_bed_1]) * 1u"L/kg" + 0.95u"L" rtol = 1e-6
    # the 5 gallon cooler is too small for this mash
    @test any(o -> o.vessel == :mashtun, overfilled(res, q))
    @test conserved(brew(q), q)
end

# The readers of quantities of `src/beerjson.jl`, a branch per unit name, against the tables
# of BeerJSON.jl: every unit of a kind is read, and read as `BeerJSON.quantity` reads it.
@testset "Quantities" begin
    readers = ((BrewQuiver._BJ_VOLUMES, BeerJSON.VolumeUnitType, BeerJSON.VolumeType,
                BrewQuiver._bj_volume, u"L"),
               (BrewQuiver._BJ_MASSES, BeerJSON.MassUnitType, BeerJSON.MassType,
                BrewQuiver._bj_mass, u"kg"),
               (BrewQuiver._BJ_TIMES, BeerJSON.TimeUnitType, BeerJSON.TimeType,
                BrewQuiver._bj_time, u"minute"),
               (BrewQuiver._BJ_TEMPERATURES, BeerJSON.TemperatureUnitType,
                BeerJSON.TemperatureType, BrewQuiver._bj_temperature, u"°C"),
               (BrewQuiver._BJ_COLORS, BeerJSON.ColorUnitType, BeerJSON.ColorType,
                BrewQuiver._bj_color, u"SRM"),
               (BrewQuiver._BJ_PERCENTS, BeerJSON.PercentUnitType, BeerJSON.PercentType,
                BrewQuiver._bj_percent, u"percent"),
               (BrewQuiver._BJ_RATIOS, BeerJSON.SpecificVolumeUnitType,
                BeerJSON.SpecificVolumeType, BrewQuiver._bj_ratio, u"L/kg"))
    for (table, U, T, read, to) in readers
        # the same unit names as BeerJSON, with the same units
        @test sort!(first.(collect(table))) == sort!(collect(keys(BeerJSON.unit_table(U))))
        for (name, unit) in table
            @test BeerJSON.unit_table(U)[name] === unit
            x = T(U(name), name == "C" || name == "F" ? 20 : 2)
            @test read(x) ≈ uconvert(to, quantity(x)) rtol = 1e-12
            @test read(x) isa typeof(1.0 * to)
        end
        @test read(nothing) === nothing
        @test_throws ArgumentError read(T(U("no such unit"), 1))
    end

    # a concentration is read in milligrams per litre, parts per million and per billion
    # through the density of water
    @test sort!(first.(collect(BrewQuiver._BJ_CONCENTRATIONS))) ==
          sort!(collect(keys(BeerJSON.unit_table(BeerJSON.ConcentrationUnitType))))
    for (name, unit) in BrewQuiver._BJ_CONCENTRATIONS
        @test BeerJSON.unit_table(BeerJSON.ConcentrationUnitType)[name] === unit
        x = BeerJSON.ConcentrationType(BeerJSON.ConcentrationUnitType(name), 2)
        @test BrewQuiver._bj_concentration(x) ≈ BrewQuiver._mgL(quantity(x)) rtol = 1e-12
    end
    @test BrewQuiver._bj_concentration(nothing) === nothing
    @test_throws ArgumentError BrewQuiver._bj_concentration(
        BeerJSON.ConcentrationType(BeerJSON.ConcentrationUnitType("no such unit"), 1))

    # a gravity is read as a specific gravity, degrees Plato and Brix through the equivalence
    # of the formulas
    @test sort!(first.(collect(BrewQuiver._BJ_GRAVITIES))) ==
          sort!(collect(keys(BeerJSON.unit_table(BeerJSON.GravityUnitType))))
    for (name, unit) in BrewQuiver._BJ_GRAVITIES
        @test BeerJSON.unit_table(BeerJSON.GravityUnitType)[name] === unit
        x = BeerJSON.GravityType(BeerJSON.GravityUnitType(name), name == "sg" ? 1.048 : 12.0)
        @test BrewQuiver._bj_gravity(x) ≈ (name == "sg" ? quantity(x) :
              uconvert(u"sg", quantity(x), BrewingFormulas.DEFAULT_EQUIVALENCE)) rtol = 1e-12
    end

    # a count is a plain number, in any of the names of the unit "unit"
    @test sort!(collect(BrewQuiver._BJ_COUNTS)) ==
          sort!(collect(keys(BeerJSON.unit_table(BeerJSON.UnitUnitType))))
    for name in BrewQuiver._BJ_COUNTS
        @test BrewQuiver._bj_count(BeerJSON.UnitType(BeerJSON.UnitUnitType(name), 2)) === 2.0
    end
end

@testset "Unsupported" begin
    @test_throws ArgumentError quietly(() -> Quiver(sample_recipe("real", "SourMash.json")))
    @test_throws ArgumentError quietly(() -> Quiver(sample_recipe("real", "IrishMoss.json")))
    @test_logs (:warn, r"in the kettle, for a pre-boil volume") match_mode = :any Quiver(
        sample_recipe("real", "SpargeAcidification.json"))
end

end
