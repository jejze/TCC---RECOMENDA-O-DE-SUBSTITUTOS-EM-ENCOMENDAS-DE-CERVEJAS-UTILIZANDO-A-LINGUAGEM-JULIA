# =============================================================================
# TCC — Experimentos das Seções 4.5, 4.6 (4.6.1, 4.6.2) e 4.7 (4.7.1, 4.7.2)
# Julia + JuMP + HiGHS. Lê direto dos .xlsx (nada digitado à mão):
#   estilos_processados.xlsx                 -> matriz de distâncias 105x105
#   estilos_bjcp_precos_completo__1_.xlsx    -> preços (aba "Resumo - Preço Médio")
# Pacotes: using Pkg; Pkg.add(["XLSX","JuMP","HiGHS","CSV","DataFrames"])
# Execução: julia experimentos_4_5.jl      -> CSVs em resultados/ (sep ';', vírgula decimal)
# =============================================================================
using XLSX, JuMP, HiGHS, CSV, DataFrames, Printf

const ARQ_DIST   = "estilos_processados.xlsx"
const ARQ_PRECOS = "estilos_bjcp_precos.xlsx"
mkpath("resultados")
salvar(df, f) = CSV.write("resultados/" * f, df; delim=';', decimal=',')
secao(t) = println("\n", "="^78, "\n", t, "\n", "="^78)

# ---------- DADOS ---------------------------------------------------------------
raw   = XLSX.readdata(ARQ_DIST, "Planilha1", "A1:DB106")
codes = String.(raw[1, 2:end])
D     = Float64.(raw[2:end, 2:end]);  @assert size(D) == (105, 105)

normaliza(id) = (m = match(r"^(\d+)(.*)$", id);
                 m === nothing ? id : lpad(m.captures[1], 2, '0') * m.captures[2])
rp    = XLSX.readdata(ARQ_PRECOS, "Resumo - Preço Médio", "A2:D121")
preco = Dict{String,Float64}(); nome = Dict{String,String}()
for i in 1:size(rp, 1)
    rp[i, 1] === missing && continue
    k = normaliza(string(rp[i, 1])); preco[k] = Float64(rp[i, 4]); nome[k] = string(rp[i, 3])
end
for c in codes                       # 27A2..27A9 usam o preço único da categoria 27
    if startswith(c, "27A") && !haskey(preco, c)
        preco[c] = preco["27"]; nome[c] = nome["27"]
    end
end
cand = [c for c in codes if haskey(preco, c)]     # 07C1/07C2 sem preço => fora das alternativas
J    = length(cand); idx = Dict(c => i for (i, c) in enumerate(codes)); cp = [preco[c] for c in cand]

grupos = [("01B",10),("03B",6),("05D",8),("10A",5),("13C",4),("15B",4),("18B",12),("21A",6)]
I      = length(grupos)
dist   = [D[idx[g], idx[c]] for (g, _) in grupos, c in cand]
Ntot   = sum(q for (_, q) in grupos)
Bref   = sum(q * preco[g] for (g, q) in grupos)
barata = cand[argmin(cp)];  Bmin = Ntot * minimum(cp)

# ---------- MODELO MILP (substituições parciais: x_ij inteiro, x_ii permitido) ---
function resolver(B::Float64; U::Dict{String,Int}=Dict{String,Int}())
    m = Model(HiGHS.Optimizer); set_silent(m); set_attribute(m, "mip_rel_gap", 0.0)
    @variable(m, x[1:I, 1:J] >= 0, Int)
    @objective(m, Min, sum(dist[i, j] * x[i, j] for i in 1:I, j in 1:J))
    @constraint(m, [i = 1:I], sum(x[i, j] for j in 1:J) == grupos[i][2])
    @constraint(m, sum(cp[j] * x[i, j] for i in 1:I, j in 1:J) <= B + 1e-6)
    for (c, u) in U
        j = findfirst(==(c), cand); j === nothing && continue
        @constraint(m, sum(x[i, j] for i in 1:I) <= u)
    end
    t = @elapsed optimize!(m)
    st = termination_status(m)
    st == MOI.OPTIMAL || return (ok = false, status = string(st), t = t)
    X = round.(Int, value.(x))
    return (ok = true, status = "Ótimo (HiGHS)", X = X, D = sum(dist .* X),
            custo = sum(cp[j] * X[i, j] for i in 1:I, j in 1:J), t = t)
end
fracionados(r) = count(i -> count(>(0), r.X[i, :]) > 1, 1:I)   # grupos atendidos por >1 item

# Tabela de substituições: UMA LINHA POR ITEM (números alinhados ao estilo)
function tabela_subst(r, cenario, B)
    df = DataFrame(cenario=String[], orcamento=Float64[], grupo=Int[], pedido=String[],
                   item=String[], nome=String[], qtd=Int[], demanda=Int[], status=String[],
                   preco=Float64[], d=Float64[], dist_total=Float64[])
    for i in 1:I, j in 1:J
        r.X[i, j] > 0 || continue
        push!(df, (cenario, B, i, grupos[i][1], cand[j], nome[cand[j]], r.X[i, j], grupos[i][2],
                   cand[j] == grupos[i][1] ? "mantido" : "substituído", cp[j], dist[i, j],
                   dist[i, j] * r.X[i, j]))
    end
    return df
end

# =============================================================================
secao("4.5  ESTUDO DE CASO — encomenda de teste (Tabela 7) e verificação x_ii")
# =============================================================================
t7 = DataFrame(grupo=1:I, bjcp=[g for (g,_) in grupos], estilo=[nome[g] for (g,_) in grupos],
               qtd=[q for (_,q) in grupos], preco=[preco[g] for (g,_) in grupos],
               custo=[q*preco[g] for (g,q) in grupos])
salvar(t7, "tabela7_encomenda.csv"); println(t7)
@printf("N = %d | Bref = R\$ %.2f | rótulo mais barato = %s R\$ %.2f | Bmin = R\$ %.2f (%.2f%% de Bref)\n",
        Ntot, Bref, barata, minimum(cp), Bmin, 100Bmin/Bref)
r100 = resolver(Bref)
@printf("B = Bref, estoque ∞  ->  custo R\$ %.2f | D = %.4f (esperado 0,0000: 100%% dos rótulos originais)\n",
        r100.custo, r100.D)
@assert r100.D < 1e-9

# =============================================================================
secao("4.6  TRADE-OFF CUSTO x FIDELIDADE (sem limite de estoque) — Tabela 9 e Figura 4")
# =============================================================================
pcts = [1.0, 0.90, 0.80, 0.70, 0.60, 0.55]
t9 = DataFrame(cenario=String[], orcamento=Float64[], custo=Float64[], dist_total=Float64[],
               dist_media=Float64[], status=String[], tempo_s=Float64[])
subst_sem = DataFrame()
res_sem = Dict{Int,Any}()
for p in pcts
    B = p * Bref; r = resolver(B); k = round(Int, 100p); res_sem[k] = r
    push!(t9, ("Orçamento de $(k)%", B, r.custo, r.D, r.D/Ntot, r.status, r.t))
    append!(subst_sem, tabela_subst(r, "sem_estoque_$(k)%", B))
end
dext = sum(q * D[idx[g], idx[barata]] for (g, q) in grupos)       # alocação direta no mais barato
push!(t9, ("Extremo: Cerveja Mais Barata", Bmin, Bmin, dext, dext/Ntot, "Alocação direta", 0.0))
salvar(t9, "tabela9_tradeoff_sem_estoque.csv"); println(t9)

secao("4.6.1  Substituições detalhadas, cenário a cenário (sem estoque)")
salvar(subst_sem, "tabela_4_6_1_substituicoes_sem_estoque.csv")
for k in sort(collect(keys(res_sem)); rev=true)
    r = res_sem[k]; B = (k/100) * Bref
    @printf("\n-- %d%% (R\$ %.2f): custo R\$ %.2f | D = %.4f | grupos fracionados = %d\n",
            k, B, r.custo, r.D, fracionados(r))
    println(select(filter(row -> row.status == "substituído", tabela_subst(r, "", B)),
                   :grupo, :pedido, :item, :nome, :qtd, :preco, :d, :dist_total))
end

secao("4.6.2  Limite de viabilidade (varredura fina até a infactibilidade)")
viab = DataFrame(pct=Float64[], orcamento=Float64[], viavel=Bool[], D=Float64[], tempo_s=Float64[])
for p in [0.60, 0.55, 0.52, 0.51, 0.50, 0.45]
    r = resolver(p * Bref)
    push!(viab, (100p, p * Bref, r.ok, r.ok ? r.D : NaN, r.t))
end
salvar(viab, "tabela_4_6_2_viabilidade.csv"); println(viab)
@printf("Menor orçamento viável = R\$ %.2f (%.2f%% de Bref)\n", Bmin, 100Bmin/Bref)

# =============================================================================
secao("4.7  ROBUSTEZ OPERACIONAL — limites de estoque U_j + orçamento reduzido")
# =============================================================================
cenarios = Dict(
  "E1" => Dict("18B" => 4),                                          # 1 estilo
  "E3" => Dict("18B" => 4, "01B" => 4, "05D" => 4),                  # 3 estilos (caso do texto)
  "E4" => Dict("18B" => 4, "01B" => 4, "05D" => 4, "03B" => 6),      # 4 estilos, mais complexo
)
B80 = 0.80 * Bref
base80 = res_sem[80]

secao("4.7.1  Consistência matemática: D_com_estoque >= D_sem_estoque (mesmo orçamento)")
cons = DataFrame(pct=Int[], cenario=String[], D_sem=Float64[], D_com=Float64[], delta=Float64[], ok=Bool[])
for p in pcts, nm in ["E1", "E3", "E4"]
    k = round(Int, 100p); rs = res_sem[k]; rc = resolver(p * Bref; U = cenarios[nm])
    rc.ok || continue
    push!(cons, (k, nm, rs.D, rc.D, rc.D - rs.D, rc.D >= rs.D - 1e-6))
end
@assert all(cons.ok) "VIOLAÇÃO: restrição de estoque melhorou a solução"
salvar(cons, "tabela_4_7_1_consistencia.csv"); println(cons)

secao("Tabela 10 — solução ótima com estoque (cada cenário a 80% de Bref)")
for nm in ["E1", "E3", "E4"]
    r = resolver(B80; U = cenarios[nm])
    t = tabela_subst(r, nm, B80)
    t.estoque_max = [get(cenarios[nm], c, typemax(Int)) for c in t.item]      # typemax = ∞
    salvar(t, "tabela10_cenario_$(nm)_80pct.csv")
    @printf("\n[%s] custo R\$ %.2f (teto R\$ %.2f) | D = %.4f | fracionados = %d\n",
            nm, r.custo, B80, r.D, fracionados(r))
    println(select(t, :grupo, :pedido, :item, :qtd, :demanda, :estoque_max, :preco, :d, :dist_total))
end

secao("4.7.2  Tabela 11 — efeito do estoque sob o MESMO orçamento (80%)  e  comparação com as tabelas do 4.6")
t11 = DataFrame(indicador=String[], sem_estoque=Float64[], E1=Float64[], E3=Float64[], E4=Float64[])
rr = Dict(nm => resolver(B80; U = cenarios[nm]) for nm in ["E1", "E3", "E4"])
push!(t11, ("Custo obtido (R\$)", base80.custo, rr["E1"].custo, rr["E3"].custo, rr["E4"].custo))
push!(t11, ("D_total", base80.D, rr["E1"].D, rr["E3"].D, rr["E4"].D))
push!(t11, ("d_medio por un.", base80.D/Ntot, rr["E1"].D/Ntot, rr["E3"].D/Ntot, rr["E4"].D/Ntot))
push!(t11, ("Variação de D vs. sem estoque (%)", 0.0,
            100(rr["E1"].D/base80.D-1), 100(rr["E3"].D/base80.D-1), 100(rr["E4"].D/base80.D-1)))
push!(t11, ("Grupos fracionados", fracionados(base80), fracionados(rr["E1"]), fracionados(rr["E3"]), fracionados(rr["E4"])))
salvar(t11, "tabela11_efeito_estoque_80pct.csv"); println(t11)

# comparação estoque (4.7) x cada cenário da Tabela 9 (4.6): ambos os efeitos — orçamento E estoque
cmp = DataFrame(pct=Int[], orcamento=Float64[], cenario=String[], D_sem=Float64[], D_com=Float64[],
                delta=Float64[], delta_pct=Float64[], custo_com=Float64[], fracionados=Int[])
subst_est = DataFrame()
for p in pcts
    k = round(Int, 100p); rs = res_sem[k]
    for nm in ["E1", "E3", "E4"]
        rc = resolver(p * Bref; U = cenarios[nm]); rc.ok || continue
        push!(cmp, (k, p * Bref, nm, rs.D, rc.D, rc.D - rs.D,
                    rs.D > 0 ? 100(rc.D/rs.D - 1) : NaN, rc.custo, fracionados(rc)))
        append!(subst_est, tabela_subst(rc, "$(nm)_$(k)%", p * Bref))
    end
end
salvar(cmp, "comparativo_estoque_vs_tabela9.csv"); println(cmp)
salvar(subst_est, "substituicoes_com_estoque_todos_cenarios.csv")

secao("Teste de robustez do cenário mais complexo (E4): varredura fina de orçamento")
rob = DataFrame(orcamento=Float64[], D_sem=Float64[], D_E4=Float64[], delta=Float64[])
for B in range(Bref, 1.03Bmin; length = 14)
    rs = resolver(B); rc = resolver(B; U = cenarios["E4"])
    (rs.ok && rc.ok) || continue
    push!(rob, (B, rs.D, rc.D, rc.D - rs.D))
end
salvar(rob, "robustez_E4.csv"); println(rob)
println("\nConcluído. Resultados em ./resultados/")