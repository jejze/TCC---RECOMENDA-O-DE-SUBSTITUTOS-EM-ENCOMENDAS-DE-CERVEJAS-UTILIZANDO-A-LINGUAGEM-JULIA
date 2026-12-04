# =============================================================================
# main.jl — PONTO DE ENTRADA E ORQUESTRADOR DO SISTEMA
# =============================================================================
# Recomendador Interativo de Pacotes de Cervejas Ótimos (Sistema MdMCKP)
#
# Ativa o ambiente do projeto, carrega os módulos na ordem de dependência
# correta e inicia a Interface de Linha de Comando (CLI).
#
#   database.jl            -> estruturas + ingestão de dados
#   distance_calculator.jl -> normalização + distância sensorial ponderada
#   calibration.jl          -> calibração dos pesos w_k (usa distance_calculator)
#   optimization.jl         -> modelo MdMCKP (usa database + distance_calculator)
#   ranking.jl               -> ranking top-5 k-NN (usa database + distance_calculator)
#   benchmarking.jl          -> experimentos de validação (usa optimization + ranking)
#   cli.jl                   -> interface interativa (usa todos os módulos acima)
# =============================================================================

import Pkg
Pkg.activate(dirname(abspath(@__FILE__)))

include("database.jl")
include("distance_calculator.jl")
include("calibration.jl")
include("optimization.jl")
include("ranking.jl")
include("benchmarking.jl")
include("cli.jl")

function main()
    script_dir = dirname(abspath(@__FILE__))
    dados_dir = isdir(joinpath(script_dir, "dados")) ? joinpath(script_dir, "dados") : script_dir
    resultados_dir = joinpath(script_dir, "resultados")
    mkpath(resultados_dir)

    println("="^60)
    println("RECOMENDADOR DE PACOTES DE CERVEJAS ÓTIMOS — Inicializando")
    println("="^60)

    sys = BeerRecommendationSystem()
    load_system!(sys, dados_dir)          # database.jl
    compute_global_bounds!(sys)           # distance_calculator.jl
    calibrate_weights!(sys)               # calibration.jl
    build_distance_matrix!(sys)           # distance_calculator.jl

    run_cli(sys, resultados_dir)          # cli.jl
end

main()
