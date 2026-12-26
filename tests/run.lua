-- Offline test runner (Lua 5.1): lua5.1 tests/run.lua
local dir = (arg and arg[0] and arg[0]:match("^(.*)/[^/]+$")) or "tests"
package.path = dir .. "/?.lua;" .. package.path

local H = require("harness")
local suites = { "test_core", "test_game" }
for _, name in ipairs(suites) do
	local ok, err = pcall(require, name)
	if not ok then
		io.write("\n[" .. name .. "] could not run: " .. tostring(err) .. "\n")
		os.exit(1)
	end
end
os.exit(H.summary() and 0 or 1)
