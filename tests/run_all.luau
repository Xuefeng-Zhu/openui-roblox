--!strict

local process = require("@lune/process")

local interactions = require("./run_interactions")
local suites = {
	require("./run_conformance"),
	interactions,
	function()
		return interactions(true)
	end,
	require("./run_language_tests"),
	require("./run_prompt_tests"),
	require("./run_mock_tests"),
	require("./run_render_tests"),
	require("./run_widget_smoke"),
	require("./run_integrations"),
}
local failed = false
for _, run in suites do
	local counts = run()
	failed = failed or counts.passed ~= counts.total
end
if failed then
	process.exit(1)
end

require("./bench_stream")()

require("./bench_render")()
