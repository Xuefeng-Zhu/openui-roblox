--!strict

local process = require("@lune/process")
local conformance = require("./run_conformance")()
local interactions = require("./run_interactions")()
if conformance.passed ~= conformance.total or interactions.passed ~= interactions.total then
	process.exit(1)
end
