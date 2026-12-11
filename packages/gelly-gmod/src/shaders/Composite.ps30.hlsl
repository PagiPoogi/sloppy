#include "NDCQuadStages.hlsli"
#include "util/ReconstructHighBits.hlsli"
#include "material/FluidMaterial.hlsli"
#include "material/Absorption.hlsli"
#include "material/Schlicks.hlsli"
#include "source-engine/AmbientCube.hlsli"
#include "material/Diffuse.hlsli"
#include "util/CMRMap.hlsli"
#include "material/Scattering.hlsli"

// arbitrary constant for controlling the light spread for the sun, higher = less spread (concentrated)
#define SUN_SPREAD_CONSTRAIN 256.f
#define NORMAL_LIGHT_SPREAD_CONSTRAIN 280.f

// useful defines for offline debugging
//#define NORMALS_VIEW
//#define NORMALS_VIEW_DEBUG_CURVATURE
//#define VELOCITY_VIEW
sampler2D depthTex : register(s0);
sampler2D normalTex : register(s1);
sampler2D backbufferTex : register(s2);
sampler2D thicknessTex : register(s3);
samplerCUBE cubemapTex : register(s4);
sampler2D absorptionTex : register(s5);
sampler2D sceneDepthTex : register(s6);

float4 eyePos : register(c0);
float4 refractAndCubemapStrength : register(c1);

struct CompositeLight {
    float4 LightInfo;
    float4 Position;
    float4 Enabled;
};

CompositeLight lights[2] : register(c2); // next reg that can be used is c8 (2 + 6)
float4 aspectRatio : register(c8);
float4 ambientCube[6] : register(c9);
FluidMaterial material : register(c15);
float4x4 viewProjMatrix : register(c17);
float4 sunDir : register(c21);
float4 lightScaling : register(c22);
float4x4 invViewProjMatrix : register(c23);
float2 whitewaterSettings : register(c27);
float4 ssrParams : register(c28);

#define enableWhitewater whitewaterSettings.x
#define whitewaterStrength whitewaterSettings.y
#define CUBEMAP_SCALE lightScaling.z

struct PS_OUTPUT {
    float4 Color : SV_TARGET0;
    precise float Depth : SV_DEPTH;
};

static const float GELLY_DEPTH_BIAS = 0.000005f;

float3 WorldPosFromDepth(in float2 tex, in float depth) {
	float4 pos = float4(tex.x * 2.0f - 1.0f, (1.0f - tex.y) * 2.0f - 1.0f, depth, 1.0f);
    pos = mul(invViewProjMatrix, pos);
    pos.xyz /= pos.w;
    return pos.xyz;
}

float3 ComputeSunRadiance(float3 eyeDir, float3 normal) {
    float3 sunReflectionDir = reflect(-sunDir.xyz, normal);
    float3 sunSpecular = float3(1, 1, 1) * sunDir.w * 200.f; // Arbitrary multiplier

    return sunSpecular * pow(max(dot(sunReflectionDir, eyeDir), 0.0), SUN_SPREAD_CONSTRAIN);
}

float3 ComputeSpecularRadianceFromLights(float3 position, float3 normal, float3 eyePos) {
    float3 radiance = float3(0.0, 0.0, 0.0);
    float3 eyeDir = normalize(eyePos - position);
    radiance += ComputeSunRadiance(eyeDir, normal);

    [unroll]
    for (int i = 0; i < 2; i++) {
        float3 lightDir = normalize(lights[i].Position.xyz - position);
        float3 reflectionDir = reflect(-lightDir, normal);
        float specularRadiance = pow(max(dot(reflectionDir, eyeDir), 0.0), NORMAL_LIGHT_SPREAD_CONSTRAIN);

        radiance += lights[i].LightInfo.xyz * specularRadiance * lights[i].Enabled.x;
    }

    return max(radiance, float3(0.0, 0.0, 0.0));
}

float2 ApplyRefractionToUV(in float2 tex, in float thickness, in float3 normal, in float3 pos, in float3 eyeDir) {
	float3 refractionDir = refract(eyeDir, normal, 1.f / material.r_st_ior.z);
	float3 refractPos = pos + refractionDir * 8.f * max((1.f / max(0.8f, thickness)), 1);
	float4 refractPosClip = mul(viewProjMatrix, float4(refractPos, 1.f));
	float2 refractUV = refractPosClip.xy / refractPosClip.w;
	refractUV = 0.5f * refractUV + 0.5f;
	refractUV.y = 1.f - refractUV.y;

    return refractUV;
}

float3 SampleTransmission(in float2 tex, in float thickness, in float3 pos, in float3 eyeDir, in float3 normal, in float3 absorption) {
    float2 uv = ApplyRefractionToUV(tex, thickness, normal, pos, eyeDir);
    float3 transmission = tex2D(backbufferTex, uv).xyz;
    transmission *= absorption;
    return transmission;
}

float3 SampleTransmissionNoAbsorption(in float2 tex, in float thickness, in float3 pos, in float3 eyeDir, in float3 normal) {
	float2 uv = ApplyRefractionToUV(tex, thickness, normal, pos, eyeDir);
	return tex2D(backbufferTex, uv).xyz;
}

// Source's color depth is projection-space W divided by 4000.
bool ProjectSSR(float3 p, out float2 uv, out float rayDepth) {
    float4 clip = mul(viewProjMatrix, float4(p, 1.f));
    rayDepth = clip.w;
    uv = float2(0.5f, 0.5f) + clip.xy / max(clip.w, 0.001f) * float2(0.5f, -0.5f);
    return clip.w > 0.001f && all(uv > 0.f) && all(uv < 1.f);
}

float4 TraceSSR(float3 position, float3 normal, float3 direction) {
    // Offset along the eye-facing surface normal to avoid self-intersections.
    float3 origin = position + normal * 0.25f;
    float previousT = 0.f;
    float t = 0.5f;
    bool hasFront = false;
    bool validDepth = false;
    bool crossed = false;
    bool projected = false;
    [loop]
    for (int i = 0; i < 96; ++i) {
        float2 uv;
        float rayDepth;
        if (!ProjectSSR(origin + direction * t, uv, rayDepth)) break;
        projected = true;
        float sceneDepth = tex2Dlod(sceneDepthTex, float4(uv, 0.f, 0.f)).r * ssrParams.z;
        if (sceneDepth > 0.01f && sceneDepth < ssrParams.z - 1.f) {
            validDepth = true;
            float delta = rayDepth - sceneDepth;
            if (delta < 0.f) {
                hasFront = true;
                previousT = t;
            } else if (hasFront) {
                crossed = true;
                float lo = previousT;
                float hi = t;
                [loop]
                for (int j = 0; j < 8; ++j) {
                    float mid = (lo + hi) * 0.5f;
                    float2 midUV;
                    float midDepth;
                    if (!ProjectSSR(origin + direction * mid, midUV, midDepth)) break;
                    float d = tex2Dlod(sceneDepthTex, float4(midUV, 0.f, 0.f)).r * ssrParams.z;
                    if (d > 0.01f && d < ssrParams.z - 1.f && midDepth >= d) hi = mid;
                    else lo = mid;
                }
                if (!ProjectSSR(origin + direction * hi, uv, rayDepth)) break;
                sceneDepth = tex2Dlod(sceneDepthTex, float4(uv, 0.f, 0.f)).r * ssrParams.z;
                delta = rayDepth - sceneDepth;
                float tolerance = clamp(sceneDepth * 0.025f, 4.f, 24.f);
                if (sceneDepth > 0.01f && sceneDepth < ssrParams.z - 1.f && delta >= -0.5f && delta < tolerance) {
                    float2 edge = min(uv, 1.f - uv);
                    float confidence = saturate(min(edge.x, edge.y) * 12.f);
                    confidence *= 1.f - saturate(hi / 1200.f);
                    return float4(tex2Dlod(backbufferTex, float4(uv, 0.f, 0.f)).rgb, confidence);
                }
                // A depth discontinuity is not necessarily the end of the ray.
                hasFront = false;
            }
        } else {
            hasFront = false;
        }
        t += clamp(t * 0.10f, 1.f, 24.f);
        if (t > 1200.f) break;
    }
    if (ssrParams.y > 4.5f) return float4(!projected ? 1.f : 0.f, crossed ? 1.f : 0.f, validDepth ? 1.f : 0.f, 0.f);
    return float4(0.f, 0.f, 0.f, 0.f);
}

#define UNDERWATER_DEPTH_MINIMUM 0.7f
float4 Shade(VS_INPUT input, float projectedDepth) {
    if (ssrParams.y > 3.5f && ssrParams.y < 4.5f) {
        if (ssrParams.x < 0.5f) return float4(1,0,1,1);
        float3 p = WorldPosFromDepth(input.Tex, projectedDepth);
        float2 uv;
        float w;
        if (!ProjectSSR(p, uv, w)) return float4(1,0,0,1);
        float error = length(uv - input.Tex);
        return float4(saturate(error * 100.f), 1.f - saturate(error * 100.f), 0, 1);
    }
    if (ssrParams.y > 2.5f && ssrParams.y < 3.5f) {
        if (ssrParams.x < 0.5f) return float4(1, 0, 1, 1);
        float3 p = WorldPosFromDepth(input.Tex, projectedDepth);
        float w = mul(viewProjMatrix, float4(p, 1.f)).w;
        float scene = tex2Dlod(sceneDepthTex, float4(input.Tex, 0.f, 0.f)).r * ssrParams.z;
        // Green: scene lies behind fluid. Red: scene appears in front.
        float delta = scene - w;
        return float4(saturate(-delta / 64.f), saturate(delta / 64.f), saturate(scene / ssrParams.z), 1);
    }
    if (projectedDepth <= UNDERWATER_DEPTH_MINIMUM && ssrParams.y < 0.5f) {
        float thickness = tex2D(thicknessTex, input.Tex).x;
        float3 absorption = ComputeAbsorption(NormalizeAbsorption(tex2D(absorptionTex, input.Tex).xyz, thickness), thickness);
        float3 transmission = tex2D(backbufferTex, input.Tex).xyz;

        return float4(transmission * absorption, 1.f); // simple underwater effect
    }

    float2 thicknessAndVelocity = tex2D(thicknessTex, input.Tex).xw;
    float thickness = thicknessAndVelocity.x;
    float velocity = min(thicknessAndVelocity.y, 1.f) * enableWhitewater;
    velocity *= whitewaterStrength;

    float3 absorption = ComputeAbsorption(NormalizeAbsorption(tex2D(absorptionTex, input.Tex).xyz, thickness), thickness);
    float3 position = WorldPosFromDepth(input.Tex, projectedDepth);
    float3 normal = tex2D(normalTex, input.Tex).xyz;
    
    float3 eyeDir = normalize(eyePos.xyz - position);
    float3 reflectionDir = reflect(-eyeDir, normal);

    float fresnel = Schlicks(max(dot(normal, eyeDir), 0.0), material.r_st_ior.z);

    float3 specular = texCUBE(cubemapTex, reflectionDir).xyz;
	specular *= CUBEMAP_SCALE;
    [branch]
    if (ssrParams.y > 0.5f && ssrParams.x < 0.5f) return float4(1, 0, 1, 1);
    if (ssrParams.x > 0.5f && (material.r_st_ior.x < 0.95f || ssrParams.y > 0.5f)) {
        float3 rayNormal = normalize(normal);
        if (dot(rayNormal, eyeDir) < 0.f) rayNormal = -rayNormal;
        float4 hit = TraceSSR(position, rayNormal, normalize(reflect(-eyeDir, rayNormal)));
        if (ssrParams.y > 4.5f) return hit.a > 0.f ? float4(0,1,0,1) : float4(hit.rgb,1);
        if (ssrParams.y > 1.5f) return float4(hit.rgb, 1);
        if (ssrParams.y > 0.5f) return float4(1.f - hit.a, hit.a, 0, 1);
        specular = lerp(specular, hit.rgb, hit.a * (1.f - saturate(material.r_st_ior.x)));
    }
	specular += ComputeSpecularRadianceFromLights(position, normal, eyePos.xyz);
	
    float3 diffuseIrradiance = SampleAmbientCube(ambientCube, normal);
    float3 diffuse = Fr_DisneyDiffuse(
        GetNdotV(normal, eyeDir),
        GetNdotL(normal, normal), // ambient light is coming from everywhere
        GetLdotH(normal, GetHalfwayDir(eyeDir, normal)),
        material.r_st_ior.x * material.r_st_ior.x
    ) * diffuseIrradiance * material.diffuseAlbedo.rgb;

	float3 transmission = SampleTransmission(input.Tex, thickness, position, eyeDir, normal, absorption);
	transmission += lerp(diffuseIrradiance, diffuseIrradiance * float3(1.5f, 1.5f, 1.5f), 0.03f) * velocity;

	float3 scatteringLobe = ComputeScatteringRadiance(
		normal,
		normal,
		-eyeDir,
		2,
		thickness,
		material.diffuseAlbedo.rgb,
		diffuseIrradiance
	) + SampleTransmissionNoAbsorption(input.Tex, thickness, position, eyeDir, normal);
	
	scatteringLobe = (1.f - fresnel) * scatteringLobe + fresnel * specular;
	scatteringLobe *= material.r_st_ior.a;
    float3 specularTransmissionLobe = (1.f - fresnel) * transmission + fresnel * specular;

    // inverse fresnel is already applied to the diffuse lobe
    float3 diffuseSpecularLobe = diffuse + fresnel * specular;
    float3 roughLobe = (1.f - material.r_st_ior.x) * diffuseSpecularLobe + material.r_st_ior.x * diffuse;
	float3 metallicLobe = material.diffuseAlbedo.a * (specular * SchlicksConductor(material.diffuseAlbedo, max(dot(normal, eyeDir), 0.f)));

    specularTransmissionLobe *= material.r_st_ior.y;
    roughLobe *= (1.f - material.r_st_ior.y);

#if defined(NORMALS_VIEW)
    return float4(normal * 0.5f + 0.5f, 1.f);
#elif defined(NORMALS_VIEW_DEBUG_CURVATURE)
    // curvature is just the ddx and ddy of the normal, but we need to consider the world space distance between pixels
    // so we just divide by the worldspace size of the fragment
    float curvature = length(fwidth(normal));
    return float4(util::CMRMapFloat(curvature), 1.f);
#elif defined(VELOCITY_VIEW)
    return float4(util::CMRMapFloat(velocity), 1.f);
#else
    float3 weight = specularTransmissionLobe + roughLobe;
	weight *= 1.f - material.diffuseAlbedo.a;
	weight += metallicLobe;
	weight *= 1.f - material.r_st_ior.a;
	weight += scatteringLobe;

	// If metallic, we disable all other lobes and just use the metallic lobe
	// For shader model 3, it's far more performant to do this rather than
	// use actual branching.
	
	return float4(weight, 1.f);
#endif
}

PS_OUTPUT main(VS_INPUT input) {
    float4 depthFragment = tex2D(depthTex, input.Tex);
    if (depthFragment.r >= 1.f) {
        discard;
    }
    
    PS_OUTPUT output = (PS_OUTPUT)0;
    output.Color = Shade(input, depthFragment.r);
    output.Depth = depthFragment.r - GELLY_DEPTH_BIAS;
    return output;
}
