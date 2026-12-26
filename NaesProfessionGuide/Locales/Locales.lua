-- Localization: follows the client's language (GetLocale), English for anything missing.
local _, ns = ...
local locales = {}
ns.locales = locales

local ALIAS = { enGB = "enUS", esMX = "esES", ptPT = "ptBR" }

function ns.SetLocale(code)
	code = code or (_G.GetLocale and _G.GetLocale()) or "enUS"
	ns.localeCode = ALIAS[code] or code
end

function ns.RegisterLocale(code, strings)
	locales[code] = strings
end

-- ns.L.KEY: client language, then English, then the key itself.
ns.L = setmetatable({}, {
	__index = function(_, key)
		local cur = locales[ns.localeCode]
		local v = cur and cur[key]
		if v == nil then v = locales.enUS and locales.enUS[key] end
		return v or key
	end,
})

ns.SetLocale()
