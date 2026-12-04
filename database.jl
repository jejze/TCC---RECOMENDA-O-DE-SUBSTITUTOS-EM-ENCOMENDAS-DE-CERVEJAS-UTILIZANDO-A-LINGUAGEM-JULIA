using JSON
using XLSX
using DataFrames
using Random

struct StyleRecord
    id::String
    name::String
    family::String
end

struct TechnicalAttributes
    abv_min::Union{Float64,Missing}
    abv_max::Union{Float64,Missing}
    ibu_min::Union{Float64,Missing}
    ibu_max::Union{Float64,Missing}
    srm_min::Union{Float64,Missing}
    srm_max::Union{Float64,Missing}
    og_min::Union{Float64,Missing}
    og_max::Union{Float64,Missing}
    fg_min::Union{Float64,Missing}
    fg_max::Union{Float64,Missing}
end

struct CommercialData
    price::Dict{String,Float64}
    stock::Dict{String,Float64}
end

mutable struct BeerRecommendationSystem
    styles::Dict{String,StyleRecord}
    attrs::Dict{String,TechnicalAttributes}
    distance_ids::Vector{String}
    distance_mat::Matrix{Float64}
    weights::Vector{Float64}
    global_bounds::Dict{String,Tuple{Float64,Float64}}
    commercial::CommercialData

    BeerRecommendationSystem() = new(
        Dict{String,StyleRecord}(),
        Dict{String,TechnicalAttributes}(),
        String[],
        zeros(0,0),
        Float64[],
        Dict{String,Tuple{Float64,Float64}}(),
        CommercialData(Dict{String,Float64}(), Dict{String,Float64}())
    )
end

const EXCLUDED_SUBCATEGORIES = ["21C","28A","28B","28C","29A","29B","29C","30A","30B","30C","30D","31A","31B","32A","32B","33A","33B","34B","34C"]

function _strip_leading_zeros(code::AbstractString)::String
    m = match(r"^0*([0-9]+)([A-Za-z].*)?$", code)
    return m === nothing ? String(code) : m.captures[1] * (m.captures[2] === nothing ? "" : m.captures[2])
end

function resolve_style_id(styles::Dict{String,StyleRecord}, key::AbstractString)::Union{String,Nothing}
    k = String(strip(key))
    haskey(styles, k) && return k
    ku = uppercase(k)
    haskey(styles, ku) && return ku
    kn = uppercase(_strip_leading_zeros(k))
    for (sid, _) in styles
        uppercase(_strip_leading_zeros(sid)) == kn && return sid
    end
    for (sid, st) in styles
        uppercase(st.name) == uppercase(k) && return sid
    end
    return nothing
end

function _extract_numeric(val)::Union{Float64,Missing}
    val isa Number && return Float64(val)
    if val isa AbstractString
        s = replace(replace(strip(val), "," => "."), r"[^\d\.-]+" => "")
        s = rstrip(s, '.') # Remove ponto final solto (ex: "5.5.")
        isempty(s) && return missing
        try return parse(Float64, s) catch; return missing end
    end
    return missing
end

function _calculate_minmax_pair(stat)::Tuple{Float64,Float64}
    try
        if stat isa AbstractDict && haskey(stat, "min") && haskey(stat, "max")
            return (coalesce(_extract_numeric(stat["min"]), 0.0), coalesce(_extract_numeric(stat["max"]), 0.0))
        elseif stat isa AbstractDict
            mins, maxs = Float64[], Float64[]
            for subval in values(stat)
                if subval isa AbstractDict && haskey(subval, "min") && haskey(subval, "max")
                    push!(mins, coalesce(_extract_numeric(subval["min"]), 0.0))
                    push!(maxs, coalesce(_extract_numeric(subval["max"]), 0.0))
                end
            end
            isempty(mins) && return (0.0, 0.0)
            return (round(sum(mins)/length(mins); digits=3), round(sum(maxs)/length(maxs); digits=3))
        elseif stat isa AbstractString
            m = match(r"(\d+\.?\d*)\s*-\s*(\d+\.?\d*)", stat)
            return m === nothing ? (0.0, 0.0) : (parse(Float64, m.captures[1]), parse(Float64, m.captures[2]))
        elseif stat isa Number
            v = Float64(stat)
            return (v, v)
        end
    catch e
        @warn "Erro ao calcular (min,max)" exception=(e, catch_backtrace())
    end
    return (0.0, 0.0)
end

function _extract_technical_attributes(sub)::Union{TechnicalAttributes,Nothing}
    haskey(sub, "statistics") || return nothing
    stats = sub["statistics"]
    all(k -> haskey(stats, k), ["og", "fg", "abv", "ibus", "srm"]) || return nothing
    abv_min, abv_max = _calculate_minmax_pair(stats["abv"])
    ibu_min, ibu_max = _calculate_minmax_pair(stats["ibus"])
    srm_min, srm_max = _calculate_minmax_pair(stats["srm"])
    og_min, og_max   = _calculate_minmax_pair(stats["og"])
    fg_min, fg_max   = _calculate_minmax_pair(stats["fg"])
    return TechnicalAttributes(abv_min, abv_max, ibu_min, ibu_max, srm_min, srm_max, og_min, og_max, fg_min, fg_max)
end

function load_styles_from_json_or_excel(dados_dir::String)::Tuple{Dict{String,StyleRecord},Dict{String,TechnicalAttributes}}
    styles, attrs = Dict{String,StyleRecord}(), Dict{String,TechnicalAttributes}()
    json_path = joinpath(dados_dir, "bjcp.json")
    xlsx_path = joinpath(dados_dir, "estilos_processados.xlsx")

    if isfile(json_path)
        payload = JSON.parsefile(json_path)
        cats = payload["styleguide"]["category"]
        n_excluidos = 0
        for cat in cats
            cat_name = string(get(cat, "name", "Geral"))
            for sub in get(cat, "subcategory", [])
                raw_sid = string(sub["id"])
                if raw_sid in EXCLUDED_SUBCATEGORIES
                    n_excluidos += 1
                    continue
                end
                sname = string(sub["name"])
                ta = _extract_technical_attributes(sub)
                ta === nothing && continue
                sid = raw_sid
                if haskey(styles, sid)
                    suffix = 2
                    while haskey(styles, "$(raw_sid)_$(suffix)"); suffix += 1; end
                    sid = "$(raw_sid)_$(suffix)"
                end
                styles[sid] = StyleRecord(sid, sname, cat_name)
                attrs[sid] = ta
            end
        end
        println("  ✓ $(length(styles)) estilos válidos carregados de bjcp.json ($n_excluidos estilos especiais excluídos).")
    elseif isfile(xlsx_path)
        df = DataFrame(XLSX.readtable(xlsx_path, 1)) # Removido o ...
        ncols = ncol(df)
        for row in eachrow(df)
            sid = row[1]
            ismissing(sid) && continue
            sid_str = string(sid)
            sid_str in EXCLUDED_SUBCATEGORIES && continue
            name = string(row[2])
            fam = ncols >= 3 ? string(row[3]) : "Geral"
            styles[sid_str] = StyleRecord(sid_str, name, fam)
            if ncols >= 13
                num(v) = ismissing(v) ? missing : Float64(v)
                attrs[sid_str] = TechnicalAttributes(
                    num(row[4]), num(row[5]), num(row[6]), num(row[7]),
                    num(row[8]), num(row[9]), num(row[10]), num(row[11]),
                    num(row[12]), num(row[13])
                )
            end
        end
    else
        error("Nenhum arquivo de estilos encontrado em: $dados_dir")
    end
    return styles, attrs
end

function load_prices_and_stock(styles::Dict{String,StyleRecord}, price_file::AbstractString, stock_file::AbstractString)::CommercialData
    price, stock = Dict{String,Float64}(), Dict{String,Float64}()

    # 1. Leitura do arquivo prices.xlsx
    if isfile(price_file)
        df_prices = DataFrame(XLSX.readtable(price_file, 1)) # Removido o ...
        for row in eachrow(df_prices)
            key = row[1]
            ismissing(key) && continue
            sid = resolve_style_id(styles, string(key))
            sid === nothing && continue
            p_val = row[2]
            price[sid] = ismissing(p_val) ? NaN : Float64(p_val)
        end
    end

    # 2. Leitura do arquivo estoque.xlsx
    if isfile(stock_file)
        df_stock = DataFrame(XLSX.readtable(stock_file, 1)) # Removido o ...
        for row in eachrow(df_stock)
            key = row[1]
            ismissing(key) && continue
            sid = resolve_style_id(styles, string(key))
            sid === nothing && continue
            stk_val = row[2]
            stock[sid] = ismissing(stk_val) ? Inf : Float64(stk_val)
        end
    end

    # 3. Fallbacks para estilos não especificados nas planilhas
    for (sid, _) in styles
        if !haskey(price, sid) || isnan(get(price, sid, NaN))
            rng = MersenneTwister(hash(sid) % 2^31)
            price[sid] = round(max(4.0, 8.0 + 6.0 * rand(rng)), digits=2)
        end
        if !haskey(stock, sid)
            stock[sid] = Inf
        end
    end

    return CommercialData(price, stock)
end

function load_system!(sys::BeerRecommendationSystem, dados_dir::String)
    sys.styles, sys.attrs = load_styles_from_json_or_excel(dados_dir)
    n_attrs = count(a -> !ismissing(a.abv_min), values(sys.attrs))
    println("  ✓ Base de dados carregada: $(length(sys.styles)) estilos, $n_attrs com atributos técnicos completos.")
    
    price_path = joinpath(dados_dir, "prices.xlsx")
    stock_path = joinpath(dados_dir, "estoque.xlsx")
    
    sys.commercial = load_prices_and_stock(sys.styles, price_path, stock_path)
    return sys
end

get_price(sys::BeerRecommendationSystem, id::AbstractString)::Float64 = get(sys.commercial.price, String(id), 0.0)
get_stock(sys::BeerRecommendationSystem, id::AbstractString)::Float64 = get(sys.commercial.stock, String(id), Inf)