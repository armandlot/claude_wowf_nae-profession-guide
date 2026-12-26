-- Minimal test harness for Lua 5.1: loads addon files the way the game does
-- (each file receives the addon name and a shared namespace table).
local H = {}

H.root = (arg and arg[0] and arg[0]:match("^(.*)/tests/[^/]+$")) or "."

function H.load(ns, rel, addon)
	local path = H.root .. "/" .. rel
	local chunk, err = loadfile(path)
	if not chunk then error(err, 2) end
	chunk(addon or "NaesProfessionGuide", ns)
	return ns
end

-- Loads the TOC's files in order (lines that are file paths).
function H.loadToc(ns, tocRel, addon, skip)
	local dir = tocRel:match("^(.*)/[^/]+$") or "."
	for line in io.lines(H.root .. "/" .. tocRel) do
		line = line:gsub("\r", "")
		if line ~= "" and not line:match("^#") then
			local rel = line:gsub("\\", "/")
			if not (skip and skip(rel)) then H.load(ns, dir .. "/" .. rel, addon) end
		end
	end
	return ns
end

local passed, failed, current = 0, 0, "?"
function H.suite(name) current = name; io.write("\n[" .. name .. "]\n") end

function H.test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		io.write("  ok   " .. name .. "\n")
	else
		failed = failed + 1
		io.write("  FAIL " .. name .. "\n       " .. tostring(err) .. "\n")
	end
end

function H.eq(a, b, msg)
	if a ~= b then error((msg or "values differ") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

function H.near(a, b, tol, msg)
	tol = tol or 1e-6
	if type(a) ~= "number" or math.abs(a - b) > tol then
		error((msg or "not near") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
	end
end

function H.truthy(v, msg) if not v then error(msg or "expected a true value", 2) end end

function H.summary()
	io.write(string.format("\n%d passed, %d failed\n", passed, failed))
	return failed == 0
end

return H
