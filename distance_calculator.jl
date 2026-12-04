const ATTR_FIELDS = (:abv_min, :abv_max, :ibu_min, :ibu_max, :srm_min, :srm_max, :og_min, :og_max, :fg_min, :fg_max)
const ATTR_NAMES = ["ABV_min", "ABV_max", "IBU_min", "IBU_max", "SRM_min", "SRM_max", "OG_min", "OG_max", "FG_min", "FG_max"]

normalize_minmax(x, min_val, max_val, low=-1, high=1) = max_val == min_val ? 0.0 : ((x - min_val) / (max_val - min_val)) * (high - low) + low

function compute_global_bounds!(sys::BeerRecommendationSystem)
    valid_attrs = [a for a in values(sys.attrs) if !ismissing(a.abv_min)]
    isempty(valid_attrs) && error("Nenhum estilo possui atributos técnicos válidos.")
    for (field, name) in zip(ATTR_FIELDS, ATTR_NAMES)
        values_attribute = [getfield(a, field) for a in valid_attrs if !ismissing(getfield(a, field))]
        !isempty(values_attribute) && (sys.global_bounds[name] = (minimum(values_attribute), maximum(values_attribute)))
    end
    return sys.global_bounds
end

function raw_vector(sys::BeerRecommendationSystem, style_id::AbstractString)::Union{Vector{Float64},Nothing}
    haskey(sys.attrs, style_id) || return nothing
    attr = sys.attrs[style_id]; ismissing(attr.abv_min) && return nothing
    vals = [getfield(attr, f) for f in ATTR_FIELDS]
    any(ismissing, vals) && return nothing
    return Float64.(vals)
end

function normalized_vector(sys::BeerRecommendationSystem, style_id::AbstractString)::Union{Vector{Float64},Nothing}
    haskey(sys.attrs, style_id) || return nothing
    attr = sys.attrs[style_id]; ismissing(attr.abv_min) && return nothing
    isempty(sys.global_bounds) && compute_global_bounds!(sys)
    vector = Vector{Float64}(undef, length(ATTR_FIELDS))
    for (index, (field, name)) in enumerate(zip(ATTR_FIELDS, ATTR_NAMES))
        value = getfield(attr, field); ismissing(value) && return nothing
        min_value, max_value = sys.global_bounds[name]
        vector[index] = normalize_minmax(Float64(value), min_value, max_value)
    end
    return vector
end

function weighted_euclidean(u::Vector{Float64}, v::Vector{Float64}, weights::Vector{Float64})::Float64
    length(u) == length(v) || error("Vetores possuem tamanhos diferentes.")
    length(u) == length(weights) || error("Quantidade de pesos incompatível.")
    return sqrt(sum(((u[k] - v[k])^2) * weights[k] for k in eachindex(u)))
end

function build_distance_matrix!(sys::BeerRecommendationSystem)
    isempty(sys.weights) && error("Pesos não calibrados. Execute calibrate_weights! antes.")
    ids = sort(collect(keys(sys.attrs))); filter!(id -> normalized_vector(sys, id) !== nothing, ids)
    n = length(ids); vectors = Dict{String,Vector{Float64}}()
    for id in ids; vectors[id] = normalized_vector(sys, id); end
    distance_matrix = zeros(Float64, n, n)
    for i in 1:n, j in i+1:n
        distance = weighted_euclidean(vectors[ids[i]], vectors[ids[j]], sys.weights)
        distance_matrix[i, j] = distance; distance_matrix[j, i] = distance
    end
    sys.distance_ids = ids; sys.distance_mat = distance_matrix
    println("✓ Matriz de distância construída: $(n)x$(n)")
    return sys
end

function get_distance(sys::BeerRecommendationSystem, id_a::AbstractString, id_b::AbstractString)::Float64
    isempty(sys.distance_ids) && build_distance_matrix!(sys)
    ia = findfirst(id -> uppercase(_strip_leading_zeros(id)) == uppercase(_strip_leading_zeros(id_a)), sys.distance_ids)
    ib = findfirst(id -> uppercase(_strip_leading_zeros(id)) == uppercase(_strip_leading_zeros(id_b)), sys.distance_ids)
    (ia === nothing || ib === nothing) && return 999.0
    return sys.distance_mat[ia, ib]
end