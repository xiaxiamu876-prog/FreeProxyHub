#version 460 core
#include <flutter/runtime_effect.glsl>

// 真球面地球：逐像素反投影到单位球，采样等距圆柱贴图。
// 边缘大陆自然压缩（球面投影），南极白带钳制+融海洋色，不露白带。
uniform vec2 uSize;    // 画布尺寸(px)
uniform float uYaw;    // 视线中心经度(弧度)，随自转推进
uniform float uTilt;   // 视线中心纬度(弧度)，演示约 18°
uniform sampler2D uTex;

out vec4 fragColor;

const float PI = 3.141592653589793;

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec2 p = uv * 2.0 - 1.0;
  p.y = -p.y;
  float r2 = dot(p, p);
  float r = sqrt(r2);
  if (r > 1.0) {
    fragColor = vec4(0.0);
    return;
  }
  float z = sqrt(max(0.0, 1.0 - r2));
  vec3 n = vec3(p, z); // 视空间球面法线

  // 逆旋转：先绕 X 逆倾角，再绕 Y 逆偏航 -> 地理坐标系球面点
  float cx = cos(uTilt), sx = sin(uTilt);
  vec3 a = vec3(n.x, n.y * cx + n.z * sx, -n.y * sx + n.z * cx);
  float cy = cos(uYaw), sy = sin(uYaw);
  vec3 s = vec3(a.x * cy - a.z * sy, a.y, a.x * sy + a.z * cy);

  float lat = asin(clamp(s.y, -1.0, 1.0));
  float lon = atan(s.x, s.z);
  vec2 tuv = vec2(fract(lon / (2.0 * PI) + 0.5),
                  0.5 - lat / PI);
  // 南极钳制：贴图 0.88 以下为南极白带，采样上限 0.855
  tuv.y = clamp(tuv.y, 0.012, 0.855);
  vec3 base = texture(uTex, tuv).rgb;
  // 高南纬融回深海色，彻底不露白带/国界式硬边
  float south = smoothstep(-0.96, -1.25, lat); // 约 -55° -> -72°
  base = mix(base, vec3(0.015, 0.10, 0.24), south * 0.92);
  // 北极同样轻融，避免冰盖硬白
  float north = smoothstep(1.22, 1.48, lat);
  base = mix(base, vec3(0.03, 0.16, 0.34), north * 0.55);

  // 色调：海洋压深、大陆青色提亮（演示深蓝发光大陆）
  base = pow(base, vec3(1.28)) * vec3(0.58, 0.88, 1.10);

  // 昼夜明暗：演示光源 L=(-0.55,0.42,0.78) 左上受光
  vec3 L = normalize(vec3(-0.55, 0.42, 0.78));
  float d = dot(n, L);
  float day = smoothstep(-0.55, 0.75, d);
  vec3 col = base * (0.30 + 0.80 * day);
  col += vec3(0.02, 0.05, 0.12) * (1.0 - day);

  // 经纬线（球面坐标，随球转，靠边自然压缩变密）
  vec2 g = vec2(lon / (PI / 12.0), lat / (PI / 12.0)); // 每 15°
  vec2 gw = fwidth(g) + 1e-5;
  vec2 gl2 = abs(fract(g - 0.5) - 0.5) / gw;
  float line = 1.0 - min(min(gl2.x, gl2.y), 1.0);
  col += vec3(0.35, 0.78, 1.0) * line * 0.10 * (0.35 + 0.65 * z);

  // 镜面高光（左上）
  vec3 hv = normalize(L + vec3(0.0, 0.0, 1.0));
  float spec = pow(max(dot(n, hv), 0.0), 90.0);
  col += vec3(0.55, 0.80, 1.0) * spec * 0.35;

  // 大气 rim：演示 rim=pow(1-n.z,2.6)*青*0.85
  float rim = pow(1.0 - z, 2.6);
  col += vec3(0.16, 0.62, 1.0) * rim * 0.85;

  float alpha = smoothstep(1.0, 0.996, r);
  fragColor = vec4(col * alpha, alpha);
}
