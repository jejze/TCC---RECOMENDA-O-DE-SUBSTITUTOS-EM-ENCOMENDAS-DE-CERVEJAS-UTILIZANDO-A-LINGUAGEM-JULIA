# =============================================================================
# cli.jl — INTERFACE DE LINHA DE COMANDO INTERATIVA
# =============================================================================
# Responsabilidade: menus paginados, coleta da encomenda ideal do usuário
# (estilos e quantidades) e do orçamento disponível (B), e apresentação /
# exportação dos resultados da otimização (incluindo informações de Estoque).
# =============================================================================

using Printf
using DataFrames
using XLSX

# -----------------------------------------------------------------------------
# Listagem paginada de estilos disponíveis (com Preço e Estoque)
# -----------------------------------------------------------------------------

function list_available_styles(sys::BeerRecommendationSystem; page_size::Int=20)
    ids = sort(collect(keys(sys.styles)), by = id -> begin
        m = match(r"^(\d+)([A-Za-z]*)$", _strip_leading_zeros(id))
        m === nothing ? (999, id) : (parse(Int, m.captures[1]), m.captures[2])
    end)
    n = length(ids)
    pages = ceil(Int, n / page_size)
    page = 1
    while true
        lo = (page - 1) * page_size + 1
        hi = min(page * page_size, n)
        println("\n  Estilos BJCP Disponíveis (Página $page/$pages):")
        println("  " * "─"^68)
        @printf("  %-6s %-32s %-12s %-10s\n", "Código", "Nome do Estilo", "Preço/Un.", "Estoque")
        println("  " * "─"^68)
        for i in lo:hi
            sid = ids[i]
            stk = get_stock(sys, sid)
            stk_str = isinf(stk) ? "∞ (Inf)" : string(round(Int, stk))
            prc = get_price(sys, sid)
            @printf("  %-6s %-32s R\$ %-9.2f %-10s\n", 
                    sid, sys.styles[sid].name[1:min(30, end)], prc, stk_str)
        end
        println("  " * "─"^68)
        if page < pages
            print("  [ENTER] Próxima página | [Q] Sair da lista: ")
            cmd = uppercase(String(strip(readline())))
            cmd == "Q" && break
            page += 1
        else
            print("  [Fim da lista — Pressione ENTER para continuar]: ")
            readline()
            break
        end
    end
end

# -----------------------------------------------------------------------------
# Coleta de entrada do usuário
# -----------------------------------------------------------------------------

function prompt_style_id!(sys::BeerRecommendationSystem, idx::Int)::String
    println("\n" * "─"^60)
    println("SELEÇÃO DO ESTILO Nº $idx A SER SUBSTITUÍDO (Digite [L] para listar todos)")
    println("─"^60)
    while true
        print("Digite o código BJCP (ex: 1A, 21B, 01A): ")
        raw = String(strip(readline()))
        if uppercase(raw) == "L"
            list_available_styles(sys)
            continue
        end
        sid = resolve_style_id(sys.styles, raw)
        if sid !== nothing
            stk = get_stock(sys, sid)
            stk_str = isinf(stk) ? "∞" : string(round(Int, stk))
            println("  ✓ Confirmado: [$sid] $(sys.styles[sid].name) | Estoque Atual: $stk_str un/L")
            return sid
        end
        println("  ✗ Código \"$raw\" não encontrado no sistema. Tente novamente.")
    end
end

function read_int(prompt_str::String)::Int
    while true
        print(prompt_str)
        v = tryparse(Int, String(strip(readline())))
        if v === nothing || v <= 0
            println("  ⚠ Digite um número inteiro positivo válido.")
        else
            return v
        end
    end
end

function read_float(prompt_str::String)::Float64
    while true
        print(prompt_str)
        v = tryparse(Float64, String(strip(readline())))
        if v === nothing || v <= 0
            println("  ⚠ Digite um valor decimal positivo válido.")
        else
            return v
        end
    end
end

"""
    collect_user_inputs(sys) -> (desired_items, budget)

Coleta interativamente a encomenda ideal do usuário (estilos e quantidades)
e o orçamento total disponível.
"""
function collect_user_inputs(sys::BeerRecommendationSystem)
    println("\n" * "="^60)
    println("ENTRADA DE DADOS DA RECOMENDAÇÃO DE CERVEJAS")
    println("="^60)

    n_styles = read_int("Quantos estilos de cerveja você deseja SUBSTITUIR? ")
    desired_items = Tuple{String,Int}[]

    for i in 1:n_styles
        sid = prompt_style_id!(sys, i)
        qty = read_int("  Quantidade necessária para o estilo \"$(sys.styles[sid].name)\" (un/L): ")
        push!(desired_items, (sid, qty))
    end

    budget = read_float("\nOrçamento total limite disponível para a compra dos substitutos (R\$): ")
    return desired_items, budget
end

# -----------------------------------------------------------------------------
# Apresentação e exportação dos resultados (com exibições de estoque)
# -----------------------------------------------------------------------------

function print_and_save_results(sys::BeerRecommendationSystem, sol::Dict{String,Any}, resultados_dir::String)
    println("\n" * "="^78)
    println(" PAINEL DE RECOMENDAÇÃO DE SUBSTITUTOS (TOP 5 + SELEÇÃO ÓTIMA)")
    println("="^78)

    for (target_id, q_i) in sol["desired_items"]
        nome_alvo = sys.styles[target_id].name
        println("\n" * "─"^78)
        println("🎯 ESTILO SOLICITADO: [$target_id] $nome_alvo | Demanda: $q_i un/L")
        println("─"^78)

        top5 = get_top_substitutes(sys, target_id, top_k=5)
        println(" TOP 5 SUBSTITUTOS TÉCNICOS DIRETOS (Menor Distância d(i,j)):")
        @printf("  %-4s %-8s %-28s %-10s %-11s %-10s\n", "Rank", "Código", "Nome da Cerveja", "Distância", "Preço/Un.", "Estoque")
        println("  " * "─"^74)
        for (r, s) in enumerate(top5)
            stk = get_stock(sys, s.id)
            stk_str = isinf(stk) ? "∞ (Inf)" : string(round(Int, stk))
            @printf("   #%d   %-8s %-28s %-10.4f R\$ %-8.2f %-10s\n",
                    r, s.id, s.nome[1:min(26, end)], s.distancia, s.preco, stk_str)
        end

        if sol["feasible"] && haskey(sol["selections"], target_id)
            println("\n 💡 SELEÇÃO ÓTIMA PARA SEU ORÇAMENTO E ESTOQUE:")
            for sel in sol["selections"][target_id]
                stk = get_stock(sys, sel["substituto"])
                stk_str = isinf(stk) ? "∞ (Infinito)" : string(round(Int, stk))
                @printf("    -> Recomendado: [%s] %s\n", sel["substituto"], sel["nome"])
                @printf("       Comprar: %d un/L a R\$ %.2f/un (Custo: R\$ %.2f) | Distância: %.4f | Estoque Disp.: %s\n",
                        sel["quantidade"], sel["preco_unitario"], sel["custo_total"], sel["distancia"], stk_str)
            end
        end
    end

    println("\n" * "="^78)
    println("RESUMO GERAL DO PACOTE DE RECOMENDAÇÃO:")
    if sol["feasible"]
        total_qty = sum(q for (_, q) in sol["desired_items"])
        @printf("  • Custo Total do Pacote: R\$ %.2f (%.1f%% do Orçamento limite de R\$ %.2f)\n",
                sol["total_cost"], sol["budget_used_pct"], sol["budget"])
        @printf("  • Distância Técnica Total: %.4f\n", sol["total_distance"])
        @printf("  • Distância Média por Unidade: %.4f\n", sol["total_distance"] / total_qty)

        rows = NamedTuple[]
        for (target_id, sels) in sol["selections"], s in sels
            stk = get_stock(sys, s["substituto"])
            push!(rows, (
                estilo_original    = target_id,
                substituto_id      = s["substituto"],
                substituto_nome    = s["nome"],
                quantidade         = s["quantidade"],
                preco_unitario     = s["preco_unitario"],
                custo_total        = s["custo_total"],
                distancia          = s["distancia"],
                estoque_disponivel = isinf(stk) ? "Infinito" : round(Int, stk)
            ))
        end

        mkpath(resultados_dir)
        path_excel = joinpath(resultados_dir, "analise_da_recomendacao.xlsx")
        XLSX.writetable(path_excel, "Recomendacao_Otima" => DataFrame(rows), overwrite=true)
        println("\n✓ Planilha Excel com os resultados exportada em: $path_excel")
    else
        println("  ✗ Pacote infactível com o orçamento ou estoque disponível fornecido.")
    end
    println("="^78)
end

# -----------------------------------------------------------------------------
# Menu principal
# -----------------------------------------------------------------------------

"""
    run_cli(sys, resultados_dir)

Loop principal do menu interativo: coleta a encomenda do usuário, resolve o
MdMCKP e apresenta/exporta os resultados.
"""
function run_cli(sys::BeerRecommendationSystem, resultados_dir::String)
    while true
        println("\n" * "="^60)
        println("MENU PRINCIPAL - SISTEMA DE RECOMENDAÇÃO DE CERVEJAS")
        println("="^60)
        println("  [1] Informar Preferências e Iniciar Recomendação")
        println("  [2] Executar Benchmarking Comparativo (k-NN / Heurística / MdMCKP)")
        println("  [3] Executar Análise de Sensibilidade Orçamentária")
        println("  [0] Sair")
        print("\nEscolha uma opção: ")
        opt = String(strip(readline()))

        if opt == "1"
            desired_items, budget = collect_user_inputs(sys)
            sol = optimize_mckp(sys, desired_items, budget)
            print_and_save_results(sys, sol, resultados_dir)
        elseif opt == "2"
            desired_items, budget = collect_user_inputs(sys)
            run_comparative_benchmark(sys, desired_items, budget; resultados_dir=resultados_dir)
        elseif opt == "3"
            desired_items, _ = collect_user_inputs(sys)
            run_budget_sensitivity(sys, desired_items, resultados_dir)
        elseif opt == "0"
            println("\nEncerrando o programa.")
            break
        else
            println("\n⚠ Opção inválida. Digite 0, 1, 2 ou 3.")
        end
    end
end