# =============================================================================
# optimization.jl — MODELO MdMCKP (Multidimensional Multiple-Choice Knapsack)
# =============================================================================

using JuMP
using HiGHS
import MathOptInterface as MOI
using Printf

"""
    optimize_mckp(sys, desired_items, budget; verbose=true) -> Dict{String,Any}

Resolve o MdMCKP para a encomenda `desired_items::Vector{Tuple{String,Int}}`
(pares estilo_id => quantidade desejada) sob o orçamento `budget`.
"""
function optimize_mckp(sys::BeerRecommendationSystem, desired_items::Vector{Tuple{String,Int}},
                        budget::Float64; verbose::Bool=true)
    if verbose
        println("\n" * "="^60)
        println("EXECUTANDO OTIMIZAÇÃO MdMCKP (JuMP + HiGHS)")
        println("="^60)
    end

    model = Model(HiGHS.Optimizer)
    set_silent(model)

    x = Dict{Tuple{Int,String},VariableRef}()
    substitute_pool = Dict{Int,Vector{String}}()

    # 1. Criação das variáveis para cada grupo de demanda gi
    for (gi, (target_id, q_i)) in enumerate(desired_items)
        # Exclusão da cerveja original (x_ii = 0)
        cands = [j for j in keys(sys.styles)
                 if uppercase(_strip_leading_zeros(j)) != uppercase(_strip_leading_zeros(target_id))]
        substitute_pool[gi] = cands

        for j in cands
            # Limite individual: a alocação de j para o grupo gi não supera a demanda q_i do grupo
            #alterar a ordem da variavel 15, conjunto dos numer
            x[(gi, j)] = @variable(model, lower_bound = 0, upper_bound = q_i, integer = true)
        end
    end

    # 2. RESTRIÇÃO GLOBAL DE ESTOQUE: \sum_i x_ij <= U_j
    # Acumula e restringe a alocação do item 'j' somado sobre TODOS os grupos
    all_substitutes = Set{String}()
    for gi in 1:length(desired_items)
        union!(all_substitutes, substitute_pool[gi])
    end

    for j in all_substitutes
        stock_j = get_stock(sys, j)
        if isfinite(stock_j) && stock_j >= 0
            @constraint(model,
                sum(x[(gi, j)] for gi in 1:length(desired_items) if j in substitute_pool[gi]) <= stock_j
                #mudar referencia bibliografica, relação precisa ser 1 para 1, codigo e texto
                )
        end
    end

    # 3. Função Objetivo: Minimização da distância sensorial total
    @objective(model, Min,
        sum(get_distance(sys, desired_items[gi][1], j) * x[(gi, j)]
            for gi in 1:length(desired_items) for j in substitute_pool[gi]))

    # 4. Restrição de Atendimento Total por Grupo: \sum_{j \in S_i} x_ij = q_i
    for (gi, (_, q_i)) in enumerate(desired_items)
        @constraint(model, sum(x[(gi, j)] for j in substitute_pool[gi]) == q_i)
    end

    # 5. Restrição Orçamentária Global
    @constraint(model,
        sum(get_price(sys, j) * x[(gi, j)]
            for gi in 1:length(desired_items) for j in substitute_pool[gi]) <= budget)

    elapsed = @elapsed optimize!(model)

    status = termination_status(model)
    is_feasible = status in (MOI.OPTIMAL, MOI.FEASIBLE_POINT, MOI.LOCALLY_SOLVED)

    result = Dict{String,Any}(
        "status"          => string(status),
        "feasible"        => is_feasible,
        "desired_items"   => desired_items,
        "budget"          => budget,
        "total_cost"      => 0.0,
        "total_distance" => is_feasible ? objective_value(model) : nothing,
        "selections"      => Dict{String,Vector{Dict{String,Any}}}(),
        "solve_time_s"    => elapsed,
    )

    if !is_feasible
        verbose && println("✗ Infactível: o orçamento de R\$ $(@sprintf("%.2f", budget)) é insuficiente para montar o pacote.")
        return result
    end

    total_cost = 0.0
    for (gi, (target_id, _)) in enumerate(desired_items)
        sels = Dict{String,Any}[]
        for j in substitute_pool[gi]
            q_val = value(x[(gi, j)])
            q_val < 0.5 && continue
            q_int = round(Int, q_val)
            d_ij  = get_distance(sys, target_id, j)
            c_j   = get_price(sys, j)
            push!(sels, Dict{String,Any}(
                "substituto"     => j,
                "nome"           => sys.styles[j].name,
                "quantidade"     => q_int,
                "preco_unitario" => c_j,
                "custo_total"    => c_j * q_int,
                "distancia"      => d_ij,
            ))
            total_cost += c_j * q_int
        end
        result["selections"][target_id] = sels
    end
    result["total_cost"] = total_cost
    result["budget_used_pct"] = budget > 0 ? 100 * total_cost / budget : 0.0

    return result
end