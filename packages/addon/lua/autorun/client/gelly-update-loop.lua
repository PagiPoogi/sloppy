local logging = include("gelly/logging.lua")
local ssrEnabled = CreateClientConVar("gelly_ssr", "0", true, false, "Experimental Gelly screen-space reflections", 0, 1)
local ssrDepthPreview = CreateClientConVar("gelly_ssr_depth_preview", "0", false, false, "Preview Gelly SSR scene depth", 0, 1)
local ssrDebug = CreateClientConVar("gelly_ssr_debug", "0", false, false, "SSR debug: 1=hits, 2=raw reflections, 3=depth agreement, 4=projection, 5=ray failure", 0, 5)
local ssrDepthScale = CreateClientConVar("gelly_ssr_depth_scale", "4000", true, false, "Scene depth decoding scale", 1, 32768)
local lastDepthRequest = -1
local lastCaptureSuccess = nil

local ENVBALLS_MODEL_PATH = "models/shadertest/envballs.mdl"

GELLY_SIM_TIMESCALE = 10
GELLY_SIM_RATE_HZ = 60
SIMULATE_GELLY = true

local lastTimescale = GELLY_SIM_TIMESCALE
local lastRate = GELLY_SIM_RATE_HZ
local lastSimTime = SysTime()

local function isGellyActive()
	return gelly.GetStatus().ActiveParticles > 0
end

hook.Add("GellyLoaded", "gelly.update-loop", function()
	-- GMod renders its own color-encoded scene depth before the main opaque pass.
	hook.Add("NeedsDepthPass", "gelly.ssr.depth", function()
		if ssrDepthPreview:GetBool() or (ssrEnabled:GetBool() and isGellyActive()) then
			lastDepthRequest = FrameNumber()
			return true
		end
	end)

	hook.Add("RenderScreenspaceEffects", "gelly.ssr.preview", function()
		if ssrDepthPreview:GetBool() then
			render.DrawTextureToScreen(render.GetResolvedFullFrameDepth())
		end
	end)

	-- forces the engine to compute cubemaps for us
	local envballsModel = ClientsideModel(ENVBALLS_MODEL_PATH)

	-- by this point GellyX has loaded already
	gellyx.settings.registerOnChange("simulation_rate", function()
		GELLY_SIM_RATE_HZ = gellyx.settings.get("simulation_rate"):GetInt()
	end)

	GELLY_SIM_RATE_HZ = gellyx.settings.get("simulation_rate"):GetInt()

	local simulationStarted = false

	hook.Add("PreRender", "gelly.simulate", function()
		if lastRate ~= GELLY_SIM_RATE_HZ then
			lastRate = GELLY_SIM_RATE_HZ
		end

		if SIMULATE_GELLY then
			if lastTimescale ~= GELLY_SIM_TIMESCALE then
				lastTimescale = GELLY_SIM_TIMESCALE
				gelly.SetTimeStepMultiplier(GELLY_SIM_TIMESCALE)
			end

			local now = SysTime()
			local dt = now - lastSimTime

			if dt >= 1 / GELLY_SIM_RATE_HZ and simulationStarted then
				gelly.EndTick()
				simulationStarted = false
			end
		end
	end)

	local lastScrW = ScrW()
	local lastScrH = ScrH()
	hook.Add("RenderScene", "gelly.render", function()
		if lastScrW ~= ScrW() or lastScrH ~= ScrH() then
			lastScrW = ScrW()
			lastScrH = ScrH()
			gelly.ChangeResolution(ScrW(), ScrH(), gellyx.settings.get("resolution_scale"):GetFloat())
			GELLY_CUSTOMIZATION:AdjustSize()

			logging.warn("Rendering at %dx%d with a scale of %.2f! (detected resolution change)", ScrW(), ScrH(),
				gellyx.settings.get("resolution_scale"):GetFloat())
		end

		if isGellyActive() then
			gelly.StartRendering()
		end

		if SIMULATE_GELLY then
			local now = SysTime()
			local dt = now - lastSimTime

			if dt >= 1 / GELLY_SIM_RATE_HZ then
				lastSimTime = now
				simulationStarted = true
				gelly.BeginTick(1 / 60)
			end
		end
	end)

	hook.Add("PostDrawOpaqueRenderables", "gelly.composite", function(drawingDepth, drawingSkybox, drawing3DSkybox)
		if drawingDepth or drawingSkybox or drawing3DSkybox then return end
		if not isGellyActive() then
			envballsModel:SetPos(Vector(0, 0, -1e5))
			return
		end

		render.Model({
			model = ENVBALLS_MODEL_PATH,
			pos = EyePos() - EyeAngles():Forward() * 40,
			angle = EyeAngles(),
		}, envballsModel)
		envballsModel:SetNoDraw(true)

		gelly.EndRendering()
		if ssrEnabled:GetBool() and gelly.CaptureSSRDepth then
			local pushed = false
			local ok, captured = pcall(function()
				local depth = render.GetResolvedFullFrameDepth()
				if not depth or depth:IsError() then return false end
				render.PushRenderTarget(depth)
				pushed = true
				return gelly.CaptureSSRDepth(ssrDebug:GetInt(), ssrDepthScale:GetFloat())
			end)
			if pushed then render.PopRenderTarget() end
			local success = ok and captured == true
			if success ~= lastCaptureSuccess then
				print("[Gelly SSR] Scene depth capture: " .. (success and "OK" or tostring(captured)))
				lastCaptureSuccess = success
			end
		end

		gelly.Composite()
	end)
end)
