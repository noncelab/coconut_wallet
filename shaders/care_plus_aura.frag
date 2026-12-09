#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uPhase;
uniform float uLight;
out vec4 fragColor;

void main() {
  vec2 p = (FlutterFragCoord().xy - uSize * 0.5) / (uSize.x * 0.25);
  float radius = length(p);
  if (radius < .66 || radius > 1.99) {
    fragColor = vec4(0.0);
    return;
  }
  float a = atan(p.y, p.x);
  float t = 6.2831853 * uPhase;
  // 코코넛의 중심을 기준으로 극좌표로 나타낸 바깥 윤곽.
  float edge = .983 + .028*(cos(a)+sin(a)) - .058*sin(2.0*a)
               - .021*cos(3.0*a) + .021*sin(3.0*a);
  float d = radius - edge;
  float flutter = .5 + .5*sin(5.0*a+t+.78*sin(3.0*a-t));
  float fine = .5 + .5*cos(8.0*a-t+.9*sin(2.0*a+t));
  float up = smoothstep(-.35,.91,-sin(a));
  const vec3 dark = vec3(.32,.30,.98), bright = vec3(.24,.78,1.0), flash = vec3(.99,.53,.85);
  // 밝은 바탕에서는 후광이 윤곽 가까이에 머물게 한다.
  d *= mix(1.0, 1.7, uLight);
  float lengthOut = .17 + .18 * flutter;
  float bend=.025*sin(6.0*a-t);
  float pos=max(d,0.0);
  float veil=exp(-pos*pos/(.042+.065*up))*(.27+.13*flutter);
  float plume=pow(max(0.0,1.0-pos/max(.001,lengthOut)),1.45);
  float filament=.035+.15*flutter*flutter+.032*fine+bend;
  float ribbonDistance = (d - filament) / (.043 + .024 * fine);
  float innerDistance = (d - .022) / .069;
  float ribbon = exp(-ribbonDistance * ribbonDistance);
  float inner = exp(-innerDistance * innerDistance);
  float gate=smoothstep(-.11,.012,d);
  float alpha=gate*(.63*veil+(.24+.21*up)*plume+.40*ribbon*plume+.24*inner);
  alpha*=1.0-smoothstep(1.77,1.91,radius);
  vec3 shade=mix(dark,bright,.32+.54*flutter);
  shade=mix(shade,flash,(.35+.5*fine)*(.3+.7*ribbon));
  shade=mix(shade,shade*.81,uLight*.40);
  alpha=clamp(alpha*mix(1.0,.60,uLight),0.0,.89);
  fragColor=vec4(shade*alpha,alpha);
}
