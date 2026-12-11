--!strict

local Environment = require("./environment")

export type Options = { mode: ("light" | "dark")?, [string]: any }

local palettes = {
	dark = {
		background = { 13, 19, 32 },
		surface = { 22, 31, 48 },
		raised = { 33, 45, 67 },
		border = { 49, 64, 88 },
		text = { 238, 243, 252 },
		muted = { 163, 179, 205 },
		accent = { 124, 167, 255 },
		onAccent = { 12, 25, 53 },
		danger = { 255, 146, 153 },
		success = { 103, 222, 174 },
		warning = { 255, 201, 119 },
		charts = { { 124, 167, 255 }, { 87, 216, 173 }, { 247, 181, 110 }, { 205, 154, 255 } },
	},
	light = {
		background = { 238, 243, 251 },
		surface = { 255, 255, 255 },
		raised = { 226, 235, 249 },
		border = { 197, 209, 230 },
		text = { 24, 39, 67 },
		muted = { 76, 96, 129 },
		accent = { 43, 87, 188 },
		onAccent = { 255, 255, 255 },
		danger = { 168, 34, 58 },
		success = { 21, 117, 84 },
		warning = { 135, 82, 15 },
		charts = { { 57, 106, 216 }, { 27, 154, 114 }, { 195, 107, 30 }, { 132, 83, 207 } },
	},
}

return function(env: Environment.Environment, overrides: Options | string?): any
	local mode = if type(overrides) == "table" then overrides.mode else overrides
	local palette = if mode == "light" then palettes.light else palettes.dark
	local colors: any = {}
	for key, rgb in palette do
		if key == "charts" then
			colors.charts = {}
			for index, channel in palette.charts do
				colors.charts[index] = env.Color3.fromRGB(channel[1], channel[2], channel[3])
			end
		else
			local channel = rgb :: { number }
			colors[key] = env.Color3.fromRGB(channel[1], channel[2], channel[3])
		end
	end
	colors.font = env.Enum.Font.Gotham
	colors.boldFont = env.Enum.Font.GothamBold
	colors.monoFont = env.Enum.Font.Code
	colors.textSize = 15
	colors.radius = 10
	colors.gap = 12
	colors.padding = 16
	if type(overrides) == "table" then
		for key, value in overrides do
			colors[key] = value
		end
	end
	return colors
end
