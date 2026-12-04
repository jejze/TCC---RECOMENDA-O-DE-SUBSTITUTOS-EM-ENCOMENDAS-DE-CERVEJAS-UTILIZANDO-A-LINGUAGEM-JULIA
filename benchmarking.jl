# =============================================================================
# benchmarking.jl — EXPERIMENTOS DE VALIDAÇÃO E BENCHMARKING
# =============================================================================
# Responsabilidade:
#   1) Análise de sensibilidade orçamentária (60%-100% do orçamento de
#      referência), com exportação de planilha de resultados.
#   2) Comparação do modelo MdMCKP ótimo contra duas linhas de base:
#        a) k-NN puro, sem consideração de orçamento;
#        b) Heurística Gulosa de Substituição Sequencial.
#   3) Testes de desempenho computacional (tempo de resolução por porte
#      de instância).
#
# Baseado em: recomendador_cervejas.jl (run_budget_sensitivity) e na
# descrição metodológica das linhas de base do TCC (Seção 4.5 — Estudo de
# Caso / Seção 4.8 — Benchmarking Comparativo).
# =============================================================================

using DataFrames
using XLSX
using Printf

# -----------------------------------------------------------------------------
# Linha de base (a): k-NN puro, sem consideração de orçamento
# -----------------------------------------------------------------------------

"""
    baseline_knn(sys, desired_items) -> Dict{String,Any}

Para cada grupo, seleciona isoladamente o substituto de menor distância
técnica, ignorando completamente o custo/orçamento.
"""
function baseline_knn(sys::BeerRecommendationSystem, desired_items::Vector{Tuple{String,Int}}) 
    selections = Dict{String,Vector{Dict{String,Any}}}()
    total_cost = 0.0
    total_distance = 0.0

    for (target_id, q_i) in desired_items
        top1 = get_top_substitutes(sys, target_id, top_k=1)
        isempty(top1) && continue
        s = top1[1]
        c = s.preco * q_i
        d = s.distancia * q_i
        selections[target_id] = [Dict{String,Any}(
            "substituto" => s.id, "nome" => s.nome, "quantidade" => q_i,
            "preco_unitario" => s.preco, "custo_total" => c, "distancia" => s.distancia,
        )]
        total_cost += c
        total_distance += d
    end

    return Dict{String,Any}(
        "method" => "k-NN (sem orçamento)",
        "selections" => selections,
        "total_cost" => total_cost,
        "total_distance" => total_distance,
        "respects_budget" => missing,  # avaliado externamente contra um orçamento
    )
end

# -----------------------------------------------------------------------------
# Linha de base (b): Heurística Gulosa de Substituição Sequencial
# -----------------------------------------------------------------------------

"""
    baseline_greedy_heuristic(sys, desired_items, budget) -> Dict{String,Any}

Parte da alocação k-NN (linha de base a) e, a cada iteração, identifica o
grupo de maior custo corrente, migrando-o integralmente para a alternativa
elegível mais barata ainda não utilizada por aquele grupo, até que o custo
total respeite o orçamento (ou não haja mais alternativas a testar).
"""
function baseline_greedy_heuristic(sys::BeerRecommendationSystem, desired_items::Vector{Tuple{String,Int}}, budget::Float64)
    qty = Dict(target_id => q_i for (target_id, q_i) in desired_items)

    # Aloca cada grupo ao seu substituto mais próximo (k-NN) como ponto de partida
    current = Dict{String,String}()  # target_id => substituto alocado atualmente
    tried   = Dict{String,Set{String}}()  # substitutos já testados por grupo
    for (target_id, _) in desired_items
        top1 = get_top_substitutes(sys, target_id, top_k=1)
        isempty(top1) && continue
        current[target_id] = top1[1].id
        tried[target_id] = Set([top1[1].id])
    end

    group_cost(target_id) = get_price(sys, current[target_id]) * qty[target_id]
    total_cost() = sum(group_cost(t) for t in keys(current))

    max_iters = length(desired_items) * max(length(sys.styles), 1)
    iters = 0
    while total_cost() > budget && iters < max_iters
        iters += 1
        # grupo de maior custo corrente
        target_id = argmax(t -> group_cost(t), collect(keys(current)))

        # alternativa elegível mais barata ainda não utilizada por esse grupo
        cands = [j for j in keys(sys.styles)
                 if uppercase(_strip_leading_zeros(j)) != uppercase(_strip_leading_zeros(target_id))
                 && !(j in tried[target_id])
                 && get_stock(sys, j) >= qty[target_id]]
        isempty(cands) && break  # não há mais para onde migrar esse grupo

        sort!(cands, by = j -> get_price(sys, j))
        next_j = cands[1]
        current[target_id] = next_j
        push!(tried[target_id], next_j)
    end

    selections = Dict{String,Vector{Dict{String,Any}}}()
    total_distance = 0.0
    for (target_id, q_i) in desired_items
        haskey(current, target_id) || continue
        j = current[target_id]
        d_ij = get_distance(sys, target_id, j)
        c_j  = get_price(sys, j)
        selections[target_id] = [Dict{String,Any}(
            "substituto" => j, "nome" => sys.styles[j].name, "quantidade" => q_i,
            "preco_unitario" => c_j, "custo_total" => c_j * q_i, "distancia" => d_ij,
        )]
        total_distance += d_ij * q_i
    end

    tc = total_cost()
    return Dict{String,Any}(
        "method" => "Heurística Gulosa de Substituição Sequencial",
        "selections" => selections,
        "total_cost" => tc,
        "total_distance" => total_distance,
        "respects_budget" => tc <= budget,
        "iterations" => iters,
    )
end

# -----------------------------------------------------------------------------
# Benchmarking comparativo: k-NN vs. Heurística Gulosa vs. MdMCKP ótimo
# -----------------------------------------------------------------------------

"""
    run_comparative_benchmark(sys, desired_items, budget; resultados_dir=nothing)

Executa e compara as três abordagens — k-NN puro, Heurística Gulosa de
Substituição Sequencial e MdMCKP ótimo — sobre a mesma encomenda de teste e
o mesmo orçamento, replicando a Tabela de benchmarking comparativo do TCC.
Retorna um DataFrame e, se `resultados_dir` for informado, exporta a
planilha correspondente.
"""
function run_comparative_benchmark(sys::BeerRecommendationSystem, desired_items::Vector{Tuple{String,Int}},
                                    budget::Float64; resultados_dir::Union{String,Nothing}=nothing)
    println("\n" * "="^60)
    println("BENCHMARKING COMPARATIVO: k-NN vs. Heurística Gulosa vs. MdMCKP")
    println("="^60)

    t_knn = @elapsed r_knn = baseline_knn(sys, desired_items)
    r_knn["respects_budget"] = r_knn["total_cost"] <= budget

    t_greedy = @elapsed r_greedy = baseline_greedy_heuristic(sys, desired_items, budget)

    t_mckp = @elapsed r_mckp = optimize_mckp(sys, desired_items, budget; verbose=false)

    rows = [
        (abordagem="k-NN (sem orçamento)",
         custo_total=r_knn["total_cost"], distancia_tecnica=r_knn["total_distance"],
         respeita_orcamento=r_knn["respects_budget"], tempo_s=t_knn),
        (abordagem="Heurística Gulosa de Substituição Sequencial",
         custo_total=r_greedy["total_cost"], distancia_tecnica=r_greedy["total_distance"],
         respeita_orcamento=r_greedy["respects_budget"], tempo_s=t_greedy),
        (abordagem="MdMCKP ótimo (JuMP + HiGHS)",
         custo_total=r_mckp["total_cost"],
         distancia_tecnica=(r_mckp["feasible"] ? r_mckp["total_distance"] : missing),
         respeita_orcamento=r_mckp["feasible"], tempo_s=t_mckp),
    ]
    df = DataFrame(rows)

    println()
    for row in eachrow(df)
        @printf("  %-46s custo R\$ %8.2f | dist %8s | %s | %.4fs\n",
                row.abordagem, row.custo_total,
                ismissing(row.distancia_tecnica) ? "—" : @sprintf("%.4f", row.distancia_tecnica),
                row.respeita_orcamento ? "respeita orçamento" : "excede orçamento",
                row.tempo_s)
    end

    if resultados_dir !== nothing
        mkpath(resultados_dir)
        path = joinpath(resultados_dir, "benchmarking_comparativo.xlsx")
        XLSX.writetable(path, "Benchmarking" => df, overwrite=true)
        println("\n✓ Planilha exportada: $path")
    end

    return df
end

# -----------------------------------------------------------------------------
# Análise de sensibilidade orçamentária (60% – 100% do orçamento de referência)
# -----------------------------------------------------------------------------

"""
    run_budget_sensitivity(sys, desired_items, resultados_dir; fractions=0.6:0.1:1.0)

Executa o MdMCKP para diferentes frações do orçamento de referência (custo
dos itens originais) e exporta uma planilha com custo, distância técnica,
factibilidade e tempo de solução por cenário.
"""
function run_budget_sensitivity(sys::BeerRecommendationSystem, desired_items::Vector{Tuple{String,Int}},
                                 resultados_dir::String; fractions::AbstractVector{<:Real}=0.6:0.1:1.0)
    baseline_budget = sum(get_price(sys, id) * qty for (id, qty) in desired_items)
    if baseline_budget <= 0
        println("⚠ Orçamento de referência calculado como zero — análise de sensibilidade não executada.")
        return nothing
    end

    println("\n" * "="^60)
    println("ANÁLISE DE SENSIBILIDADE ORÇAMENTÁRIA (60%–100% do orçamento de referência)")
    println("="^60)
    println("Orçamento de referência (100% = custo dos itens originais): R\$ $(round(baseline_budget, digits=2))")

    pct, custo, distancia, factivel, tempo_s = Float64[], Float64[], Union{Float64,Missing}[], Bool[], Float64[]

    for f in fractions
        b = f * baseline_budget
        sol_f = optimize_mckp(sys, desired_items, b; verbose=false)
        push!(pct, 100f); push!(custo, sol_f["total_cost"])
        push!(distancia, sol_f["feasible"] ? sol_f["total_distance"] : missing)
        push!(factivel, sol_f["feasible"]); push!(tempo_s, sol_f["solve_time_s"])
        status_str = sol_f["feasible"] ? "OK" : "INFACTÍVEL"
        @printf("  %3d%% do orçamento -> custo R\$ %8.2f | distância %s | %.4fs | %s\n",
                round(Int, 100f), sol_f["total_cost"],
                sol_f["feasible"] ? @sprintf("%.4f", sol_f["total_distance"]) : "—",
                sol_f["solve_time_s"], status_str)
    end

    df = DataFrame(pct_orcamento=pct, custo_total=custo, distancia_tecnica_total=distancia,
                    factivel=factivel, tempo_solucao_s=tempo_s)
    mkpath(resultados_dir)
    path_xlsx = joinpath(resultados_dir, "analise_sensibilidade_orcamentaria.xlsx")
    XLSX.writetable(path_xlsx, "Sensibilidade" => df, overwrite=true)
    println("✓ Planilha exportada: $path_xlsx")

    return (df=df, path_xlsx=path_xlsx)
end

# -----------------------------------------------------------------------------
# Teste de desempenho computacional (tempo de resolução por porte de instância)
# -----------------------------------------------------------------------------

"""
    run_scalability_test(sys, resultados_dir; group_sizes=[5,10,20,30,50], budget_frac=0.85)

Mede o tempo de resolução do MdMCKP para instâncias sintéticas de tamanho
crescente (número de grupos de decisão), amostrando estilos aleatoriamente
da base carregada — replica o teste de desempenho computacional e
escalabilidade do TCC.
"""
function run_scalability_test(sys::BeerRecommendationSystem, resultados_dir::String;
                               group_sizes::Vector{Int}=[5, 10, 20, 30, 50], budget_frac::Real=0.85)
    println("\n" * "="^60)
    println("TESTE DE DESEMPENHO COMPUTACIONAL E ESCALABILIDADE")
    println("="^60)

    all_ids = collect(keys(sys.styles))
    n_grupos, tempos, custos = Int[], Float64[], Float64[]

    for n in group_sizes
        n > length(all_ids) && continue
        sample_ids = all_ids[1:n]
        items = Tuple{String,Int}[(sid, 1) for sid in sample_ids]
        ref_budget = budget_frac * sum(get_price(sys, id) for id in sample_ids)

        t = @elapsed sol = optimize_mckp(sys, items, ref_budget; verbose=false)
        push!(n_grupos, n); push!(tempos, sol["solve_time_s"]); push!(custos, sol["total_cost"])
        @printf("  %3d grupos de decisão -> %.4fs (%s)\n", n, sol["solve_time_s"],
                sol["feasible"] ? "factível" : "infactível")
    end

    df = DataFrame(n_grupos_decisao=n_grupos, tempo_solucao_s=tempos, custo_total=custos)
    mkpath(resultados_dir)
    path = joinpath(resultados_dir, "teste_escalabilidade.xlsx")
    XLSX.writetable(path, "Escalabilidade" => df, overwrite=true)
    println("✓ Planilha exportada: $path")

    return df
end
