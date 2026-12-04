# =============================================================================
# ranking.jl — RANKING TÉCNICO COMPLEMENTAR (TOP-5 k-NN)
# =============================================================================
# Responsabilidade: gerar, para cada estilo desejado, o ranking dos 5
# substitutos tecnicamente mais próximos (menor distância sensorial),
# independentemente de restrições orçamentárias — usado tanto na
# apresentação de resultados quanto como baseline em benchmarking.jl.
#
# Baseado em: recomendador_cervejas.jl (função get_top_substitutes).
# =============================================================================

"""
    get_top_substitutes(sys, target_id; top_k=5) -> Vector{NamedTuple}

Retorna os `top_k` estilos mais próximos de `target_id` (por distância
sensorial ponderada, com desempate por preço), no formato
`(id, nome, distancia, preco)`.

Fazer um pareto, 
"""
function get_top_substitutes(sys::BeerRecommendationSystem, target_id::AbstractString; top_k::Int=5)
    target_str = String(target_id)
    candidates = String[
        sid for sid in keys(sys.styles)
        if uppercase(_strip_leading_zeros(sid)) != uppercase(_strip_leading_zeros(target_str))
    ]

    sort!(candidates, by = j -> (get_distance(sys, target_str, j), get_price(sys, j)))

    results = NamedTuple[]
    for j in candidates[1:min(top_k, length(candidates))]
        push!(results, (
            id        = j,
            nome      = sys.styles[j].name,
            distancia = get_distance(sys, target_str, j),
            preco     = get_price(sys, j),
        ))
    end
    return results
end
