using Documenter
using ABMEcoSim

DocMeta.setdocmeta!(ABMEcoSim, :DocTestSetup, :(using ABMEcoSim); recursive = true)

makedocs(
    sitename = "ABMEcoSim.jl",
    modules = [ABMEcoSim],
    format = Documenter.HTML(prettyurls = get(ENV, "CI", nothing) == "true"),
    # Ark's names are re-exported by ABMEcoSim but documented by Ark.jl. They
    # are not ABMEcoSim docstrings, so this check covers only ABMEcoSim's own
    # exported names.
    checkdocs = :exports,
    pages = [
        "Home" => "index.md",
        "Tutorial" => "tutorial.md",
        "File format" => "file_format.md",
        "Concepts" => "concepts.md",
        "API" => "api.md",
    ],
)

deploydocs(
    repo = "github.com/sergiolmrivero/ABMEcoSim.jl.git",
    devbranch = "main",
    push_preview = true,
)
