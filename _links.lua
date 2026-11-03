-- Filtro pandoc usado por _render-docs.R.
-- Os .md usam links relativos ao repositório (navegáveis no GitHub); no HTML
-- publicado em docs/ eles viram:
--   x.md            -> x.html (docs/ espelha a estrutura do repositório)
--   ../src/08_x.R   -> https://github.com/.../blob/main/<caminho resolvido>
local repo = "https://github.com/Transparencia-Brasil/indicadores-encp/blob/main/"
local origem = os.getenv("DOC_ORIGEM") or ""

local function resolve(base, rel)
  local partes = {}
  for p in (base .. "/" .. rel):gmatch("[^/]+") do
    if p == ".." then
      table.remove(partes)
    elseif p ~= "." then
      table.insert(partes, p)
    end
  end
  return table.concat(partes, "/")
end

function Link(el)
  local alvo = el.target
  if alvo:match("^%a+:") or alvo:match("^#") then
    return el
  end
  local caminho, ancora = alvo:match("^([^#]*)(#?.*)$")
  if caminho:match("%.md$") then
    el.target = caminho:gsub("%.md$", ".html") .. ancora
  elseif caminho ~= "" and not caminho:match("%.html$") then
    el.target = repo .. resolve(origem, caminho) .. ancora
  end
  return el
end
