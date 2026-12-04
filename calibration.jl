using JuMP,HiGHS,Statistics
import MathOptInterface as MOI

const REFERENCE_PAIRS=[("AMERICAN LIGHT LAGER","BERLINER WEISSE",0.44),("AMERICAN LIGHT LAGER","LICHTENHAINER",0.53),("AMERICAN LIGHT LAGER","GERMAN LEICHTBIER",0.75),("AMERICAN LIGHT LAGER","AMERICAN LAGER",0.81),("AMERICAN LIGHT LAGER","CATHARINA SOUR",0.82),("AMERICAN LIGHT LAGER","GOSE",0.84),("AMERICAN LIGHT LAGER","PIWO GRODZISKIE",0.92),("AMERICAN LIGHT LAGER","CREAM ALE",0.99),("AMERICAN LIGHT LAGER","CZECH PALE LAGER",1.00),("AMERICAN LIGHT LAGER","LAMBIC",1.03),("ALTBIER","AMERICAN AMBER ALE",0.35),("ALTBIER","CALIFORNIA COMMON",0.36),("ALTBIER","STRONG BITTER",0.37),("ALTBIER","BEST BITTER",0.38),("ALTBIER","CZECH AMBER LAGER",0.56),("ALTBIER","BELGIAN PALE ALE",0.56),("ALTBIER","VIENNA LAGER",0.56),("ALTBIER","AMERICAN PALE ALE",0.57),("ALTBIER","BRITISH BROWN ALE",0.60),("ALTBIER","KENTUCKY COMMON",0.65),("SWEET STOUT","OATMEAL STOUT",0.70),("SWEET STOUT","AMERICAN PORTER",0.81),("SWEET STOUT","IRISH EXTRA STOUT",0.90),("SWEET STOUT","TROPICAL STOUT",0.96),("SWEET STOUT","IRISH STOUT",1.01),("SWEET STOUT","AMERICAN BROWN ALE",1.03),("SWEET STOUT","PRE-PROHIBITION PORTER",1.04),("SWEET STOUT","CZECH DARK LAGER",1.05),("SWEET STOUT","SCHWARZBIER",1.08)]

_clean_style_name(x::AbstractString) = uppercase(strip(
    replace(
        replace(x, r"^\d+[A-Z]?-" => ""),
        r"^HISTORICAL BEER:\s*"i => ""
    )
))

function _find_style_id_by_name(sys::BeerRecommendationSystem,name::AbstractString)
    target=_clean_style_name(name)
    for (id,s) in sys.styles
        _clean_style_name(s.name)==target&&return id
    end
    nothing
end

function calibrate_weights!(sys::BeerRecommendationSystem;verbose::Bool=true)
    n=length(ATTR_FIELDS)
    pairs=Vector{Union{Nothing,Tuple{Vector{Float64},Vector{Float64}}}}(undef,length(REFERENCE_PAIRS))

    for (i,(a,b,_)) in enumerate(REFERENCE_PAIRS)
        ia=_find_style_id_by_name(sys,a);ib=_find_style_id_by_name(sys,b)
        if ia===nothing||ib===nothing
            pairs[i]=nothing;continue
        end
        va = raw_vector(sys, ia); vb = raw_vector(sys, ib)
        pairs[i]=(va===nothing||vb===nothing) ? nothing : (va,vb)
    end

    idx=findall(!isnothing,pairs)
    isempty(idx)&&error("Nenhum par válido encontrado.")
    verbose&&println("Pares utilizados: ",length(idx))

    model=Model(HiGHS.Optimizer)
    set_silent(model)

    @variable(model,W[1:n]>=0)
    @variable(model,e[i in idx]>=0)
    @objective(model,Min,sum(e[i] for i in idx))

    for i in idx
        x,y=pairs[i];d=REFERENCE_PAIRS[i][3]
        calc=sum((x[j]-y[j])^2*W[j] for j in 1:n)
        @constraint(model,e[i]>=calc-d^2)
        @constraint(model,e[i]>=d^2-calc)
    end

    optimize!(model)
    termination_status(model)==MOI.OPTIMAL||error("Falha na otimização.")

    Wv=value.(W)
    weights=[w>0 ? sqrt(1/w) : 999.0 for w in Wv]
    sys.weights=weights

    avg=sqrt(objective_value(model)/length(idx))
    errors=[sqrt(value(e[i])) for i in idx]

    if verbose
        println("\nPesos calibrados:")
        for i in eachindex(weights)
            println(ATTR_NAMES[i]," = ",round(weights[i],digits=4))
        end
        println("Erro médio = ",round(avg,digits=4))
    end

    return (average_error=avg,optimal_weights=weights,optimal_errors=errors,style_pair_indices=idx)
end