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
	require("./run_native_controls"),
	require("./run_integrations"),
	require("./run_llm_tests"),
}
local passed, total = 0, 0
for _, run in suites do
	local counts = run()
	passed += counts.passed
	total += counts.total
end
print(string.format("All tests %d/%d", passed, total))
if passed ~= total then
	process.exit(1)
end

require("./bench_stream")()

require("./bench_render")()
