class_name ShaderFactory
extends RefCounted
## Фабрика шейдеров: корпус, моторы, ореолы, линзы. Пишет результаты в поля m.*

var m

func _init(main) -> void:
	m = main

func build() -> void:
	m.hull_shader = Shader.new()
	m.hull_shader.code = """shader_type spatial;
uniform sampler2D alb : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rgh : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D mtl : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform vec3 offset = vec3(0.0);
uniform sampler2D decal : source_color, filter_linear_mipmap;
uniform vec3 dec_o = vec3(0.0);
uniform float W = 1.2;
uniform float two_sided = 0.0;                                     // 1 = наклейка и на левом борту (ливреи ботов); у «Третьего шанса» только на правом
uniform float hex_k = 0.35;        // контрастность шестигранников (1 = как было)
uniform float rear_y = -30.0;
uniform float rear_x = 9.5;
uniform float wbot = 0.0;                                           // 1 = нижние крылья: исходные косые полоски убираются, вместо них полоски параллельно задней кромке
uniform float wb_y = -33.3;                                         // где идут полоски (координата Blender y = −z корабля)
uniform float wb_x0 = 11.4;
uniform float wb_x1 = 18.4;                                         // от корпуса до этой |x|
uniform vec4 dents[8];                                             // вмятины от ударов: xyz — центр в координатах po, w — радиус
uniform float dent_n = 0.0;
uniform float dent_deform = 1.0;                                  // 1 = вмятины продавливают вершины (толстая обшивка корпуса); 0 = только цвет/нормаль (тонкие крылья и цилиндры)
float h3(vec3 p){ return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }
float vn(vec3 p){ vec3 i = floor(p); vec3 f = fract(p); f = f * f * (3.0 - 2.0 * f); return mix(mix(mix(h3(i), h3(i + vec3(1,0,0)), f.x), mix(h3(i + vec3(0,1,0)), h3(i + vec3(1,1,0)), f.x), f.y), mix(mix(h3(i + vec3(0,0,1)), h3(i + vec3(1,0,1)), f.x), mix(h3(i + vec3(0,1,1)), h3(i + vec3(1,1,1)), f.x), f.y), f.z); }
varying vec3 po; varying vec3 no;
void vertex(){
  po = VERTEX + offset; no = NORMAL;
  if (dent_deform > 0.5) {
    float dep = 0.0;
    for (int i = 0; i < 8; i++){ if (float(i) >= dent_n) break; vec4 dd = dents[i]; float k = 1.0 - smoothstep(0.0, dd.w, distance(po, dd.xyz)); dep = max(dep, k * dd.w * (0.16 + 0.14 * vn(po * 2.3))); }
    VERTEX -= NORMAL * dep;
  }
}
float hexedge(vec2 ab){
  float H = W * 0.8660254;
  float j0 = floor(ab.y / H);
  float d1 = 1e9; float d2 = 1e9;
  for (int dj = 0; dj < 2; dj++){
    float j = j0 + float(dj);
    float off = (mod(j, 2.0) > 0.5) ? W * 0.5 : 0.0;
    float i0 = floor((ab.x - off) / W);
    for (int di = 0; di < 2; di++){
      vec2 c = vec2((i0 + float(di)) * W + off, j * H);
      float d = distance(ab, c);
      if (d < d1){ d2 = d1; d1 = d; } else if (d < d2){ d2 = d; }
    }
  }
  return d2 - d1;
}
void fragment(){
  vec3 p = vec3(po.x, -po.z, po.y);      // координаты Blender
  vec3 n = vec3(no.x, -no.z, no.y); vec3 an = abs(n);
  vec2 ab = (an.x >= an.y && an.x >= an.z) ? p.yz : ((an.y >= an.z) ? p.xz : p.xy);
  float e = hexedge(ab);
  float line = 1.0 - smoothstep(0.0, 0.07, e);
  float rear = (1.0 - smoothstep(rear_y - 3.0, rear_y, p.y)) * (1.0 - smoothstep(rear_x - 1.0, rear_x, abs(p.x)));   // задняя часть корпуса (к ней крепятся моторы): шестигранников нет
  line *= (1.0 - rear) * hex_k;
  vec3 base = texture(alb, UV).rgb;
  if (wbot > 0.5) {
    float lum = dot(base, vec3(0.3333));
    float old = 1.0 - smoothstep(0.30, 0.52, lum);                          // тёмные полоски исходной текстуры
    base = mix(base, vec3(0.86, 0.85, 0.83), old);                          // убираем их
    float ax = abs(p.x);
    float inner = smoothstep(wb_x0 - 0.3, wb_x0, ax) * (1.0 - smoothstep(wb_x1, wb_x1 + 0.3, ax));
    // полосы берём прямо из текстуры: чистый горизонтальный блок полос верхних крыльев в атласе (строки 3042..3137, 32 текселя на единицу модели), поэтому рваность и сколы те же
    float tx = 300.0 + (ax - 11.4) * 32.0;
    float ty = 3089.5 + (p.y - wb_y) * 32.0;
    vec3 stamp = texture(alb, vec2(tx, ty) / 4096.0).rgb;
    float within = 1.0 - smoothstep(1.55, 1.7, abs(p.y - wb_y));
    float st = (1.0 - smoothstep(0.30, 0.55, dot(stamp, vec3(0.3333)))) * inner * within;
    base = mix(base, stamp, st);
  }
  vec3 ob = vec3(po.x - dec_o.x, -(po.z - dec_o.z), po.y - dec_o.y);   // координаты Blender относительно начала корпуса
  float sd = n.x >= 0.0 ? 1.0 : -1.0;                                   // с левого борта наклейка зеркальная: читается слева направо
  float c0 = sd > 0.0 ? 0.8 : -3.8; float k0 = sd > 0.0 ? 1.0 : 0.78;          // слева наклейка меньше и сдвинута к корме: там круглый люк
  vec2 dv = vec2(sd * (ob.y - c0), ob.z - 0.9);
  float ca = cos(0.262); float sa = sin(0.262) * sd;
  vec2 rr = vec2(dv.x * ca + dv.y * sa, -dv.x * sa + dv.y * ca);
  vec2 uvd = rr / (vec2(12.5, 9.7) * k0) + 0.5;
  float inside = step(0.0, uvd.x) * step(uvd.x, 1.0) * step(0.0, uvd.y) * step(uvd.y, 1.0);
  vec4 dc = texture(decal, vec2(uvd.x, 1.0 - uvd.y));
  float da = dc.a * inside * step(0.85, mix(n.x, abs(n.x), two_sided));   // правый борт (нормаль +X); при two_sided и левый
  base = mix(base, dc.rgb, da);
  ALBEDO = base * (1.0 - 0.55 * line);
  ROUGHNESS = clamp(texture(rgh, UV).r + 0.15 * line, 0.0, 1.0);
  METALLIC = texture(mtl, UV).r;
  float dm = 0.0;
  for (int i = 0; i < 8; i++){ if (float(i) >= dent_n) break; vec4 dd = dents[i]; float dr = dd.w; float dj = vn(po * 1.3 + float(i)) * 0.6 + vn(po * 3.7) * 0.4; dm = max(dm, 1.0 - smoothstep(dr * 0.35, dr * (0.75 + 0.55 * dj), distance(po, dd.xyz))); }
  if (dm > 0.0){
    float rim = smoothstep(0.02, 0.2, dm) * (1.0 - smoothstep(0.2, 0.55, dm));          // кромка вмятины: ржавая полоса
    vec3 dark = ALBEDO * vec3(0.22, 0.2, 0.19);
    ALBEDO = mix(ALBEDO, dark, smoothstep(0.1, 0.5, dm) * 0.92);
    ALBEDO = mix(ALBEDO, vec3(0.38, 0.17, 0.07), rim * 0.6);
    ROUGHNESS = mix(ROUGHNESS, 0.92, dm); METALLIC = mix(METALLIC, 0.15, dm * 0.7);
    NORMAL = normalize(NORMAL + dm * (vec3(vn(po * 2.2), vn(po * 2.2 + 5.0), vn(po * 2.2 + 11.0)) - 0.5) * 2.6);
  }
}"""
	m.hull_bite_shader = Shader.new()                                           # корпус с «откусом»: дырявим по зашумлённой сфере, изнутри видна тёмная ржавчина
	var bc: String = m.hull_shader.code
	bc = bc.replace("shader_type spatial;", "shader_type spatial; render_mode cull_disabled;")
	bc = bc.replace("uniform float W = 1.2;", "uniform float W = 1.2; uniform float bite_on = 0.0; uniform vec3 bite_c = vec3(0.0); uniform float bite_r = 4.0;")
	bc = bc.replace("void fragment(){", "void fragment(){\n  if (bite_on > 0.5) { float rr0 = length(po - bite_c); float jag = vn(po * 0.9) * 0.7 + vn(po * 2.9) * 0.3; if (rr0 < bite_r * (0.5 + 0.95 * jag)) discard; }")
	bc = bc.replace("METALLIC = texture(mtl, UV).r;", "METALLIC = texture(mtl, UV).r;\n  if (!FRONT_FACING) { ALBEDO = vec3(0.17, 0.09, 0.05); ROUGHNESS = 0.95; METALLIC = 0.0; }")
	m.hull_bite_shader.code = bc
	m.flame_shader = Shader.new()
	m.flame_shader.code = """shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform float power = 0.0;
uniform float run = 1.0;
uniform vec3 col_core = vec3(0.85, 0.95, 1.00);   // как у простого конуса: светлая горячая середина
uniform vec3 col_edge = vec3(0.10, 0.35, 1.00);   // как у простого конуса: холодный синий край
uniform float fast = 0.0;                 // 1 = быстрая тонкая струя (маневровые)
uniform float root_band = 0.14;           // градиент начала: колебания прозрачности только у сопла
uniform float tip_band = 0.24;            // градиент конца: рваный прозрачный срез
uniform float flame_blur = 2.0;           // размытие текстуры пламени: уровни мипмапа (0 = чётко, 1-2 = мягче)
uniform sampler2D flame_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D wind_tex : filter_linear_mipmap, repeat_enable;
varying float t;
void vertex(){
  t = VERTEX.y + 0.5;
  float sp = 1.0 + fast * 1.8;
  float bend = pow(t, 1.5);                                             // конец струи свободнее основания
  vec2 wuv = vec2(UV.x * 2.0 + TIME * (0.14 + fast * 0.22), t * 1.8 - TIME * (0.85 + fast * 1.2) * sp);
  float w1 = textureLod(wind_tex, wuv, 0.0).r;
  float w2 = textureLod(wind_tex, wuv * vec2(1.7, 1.15) + vec2(0.31, TIME * 0.27), 0.0).r;
  VERTEX.xz += (vec2(w1, w2) * 2.0 - 1.0) * bend * 0.55;                // колыхание: конус гнётся и развевается
  VERTEX.y += (w2 - 0.5) * bend * 0.12;                                 // конец то вытягивается, то поджимается
}
void fragment(){
  float sp = 1.0 + fast * 1.8;
  vec2 fuv = vec2(UV.x * 2.0 + TIME * (0.10 + fast * 0.16), t * 1.55 - TIME * (1.25 + fast * 1.6) * sp);
  float f1 = textureLod(flame_tex, fuv, flame_blur).r;
  float f2 = textureLod(flame_tex, fuv * vec2(0.62, 0.78) + vec2(0.23 + TIME * 0.06, -TIME * (0.55 + fast * 0.8)), flame_blur).r;
  float flame = clamp((f1 * 0.82 + f2 * 0.53) * 2.2, 0.0, 1.6);
  float fcl = clamp(flame, 0.0, 1.0);                                    // еле заметные флуктуации текстуры
  vec2 wuv = vec2(UV.x * 2.0 + TIME * (0.14 + fast * 0.22), t * 1.8 - TIME * (0.85 + fast * 1.2) * sp);
  float wn = texture(wind_tex, wuv).r;
  float wn2 = texture(wind_tex, wuv * vec2(1.7, 1.15) + vec2(0.31, TIME * 0.27)).r;
  float edge = pow(clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 1.15);
  float cut = smoothstep(0.22, 0.68, wn * 0.62 + wn2 * 0.38);
  float root_g = 1.0 - smoothstep(0.0, root_band, t);
  float tip_g = smoothstep(1.0 - tip_band, 1.0, t);
  float ends = mix(1.0, cut, tip_g) * mix(1.0, 0.55 + 0.45 * cut, root_g);         // прозрачность гуляет только на градиентах начала и конца
  float a_shape = pow(max(1.0 - t, 0.0), 1.4) * edge * ends;
  vec3 c = mix(col_edge, col_core, clamp((1.0 - t) * edge * (0.92 + 0.08 * fcl), 0.0, 1.0));
  float flick = 0.93 + 0.07 * sin(TIME * (28.0 + fast * 24.0) + wn * 5.0);
  ALBEDO = c * (1.5 + power * 3.0) * (0.90 + 0.14 * fcl) * flick * run;
  ALPHA = clamp(a_shape * (0.93 + 0.07 * fcl) * flick, 0.0, 1.0) * clamp(power * 2.5, 0.0, 1.0) * run;
}"""
	m.glow_shader = Shader.new()
	m.glow_shader.code = """shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform float power = 0.0;
uniform float run = 1.0;
void fragment(){
  // плоский мерцающий диск у среза мотора, как было раньше, но чуть прозрачнее прежнего: поверх него светятся лопасти (m.blade_shader)
  float f = 0.6 + 0.34 * sin(TIME * 40.0) + 0.26 * sin(TIME * 23.7 + 1.3) + 0.2 * sin(TIME * 67.0 + 0.4);       // сильное неровное мерцание: три несоизмеримые частоты, яркость гуляет от почти нуля до ~1,4
  f = max(f, 0.05);
  f *= f * 0.6 + 0.7;                                                                                   // провалы глубже, пики резче
  vec3 col = mix(vec3(0.02, 0.2, 1.0), vec3(0.35, 0.65, 1.0), clamp(power * 1.4, 0.0, 1.0));   // в покое мерцает синим, с тягой светлеет к голубому
  ALBEDO = col * (0.4 + power * 2.5) * f * run;
  ALPHA = clamp(0.1 + power * 0.6, 0.0, 1.0) * run;
}"""
	m.marker_shader = Shader.new()
	m.marker_shader.code = """shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, fog_disabled;
instance uniform vec3 mctr = vec3(0.0);
instance uniform vec3 haxis = vec3(0.0, 0.0, -1.0);                                 // направление «спереди» ореола в осях узла: с тыла ореол скрыт
instance uniform float lit = 1.0;                                                   // огни включены
instance uniform float big = 0.0;                                                   // 1 = корабль игрока: большой яркий ореол и вблизи
uniform vec3 cold_c = vec3(0.95, 0.03, 0.07);
uniform vec3 hot_c = vec3(1.0, 0.34, 0.12);
uniform float on = 1.0;                                                            // включены ли огни (обычный параметр материала: у крыльев несколько шейдеров с instance-параметрами)
uniform float gain = 1.0;                                                           // общий множитель яркости (у ореолов прожекторов очень мал)
instance uniform float front_only = 0.0;                                         // 1 = показывать ореол только со стороны haxis (сзади не видно)
varying float dist;
varying vec3 cview;
varying float rad;
varying vec3 haxis_v;
void vertex(){
  haxis_v = (MODELVIEW_MATRIX * vec4(haxis, 0.0)).xyz;
  vec3 wc = (MODEL_MATRIX * vec4(mctr, 1.0)).xyz;
  dist = length(wc - CAMERA_POSITION_WORLD);
  float k = clamp(dist * 0.0055 / 0.9, 0.5, 12.0);
  k = mix(k, max(k, 9.0), big);
  k *= 1.4;                                                                        // общий размер ореола; форма градиентов от этого множителя не зависит
  VERTEX = mctr + (VERTEX - mctr) * k;
  cview = (MODELVIEW_MATRIX * vec4(mctr, 1.0)).xyz;
  rad = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz - cview);
}
void fragment(){
  // гладкий радиальный спад по расстоянию луча до центра: не зависит от полигонов шара
  vec3 dir = normalize(VERTEX);
  float d = length(cview - dot(cview, dir) * dir) / rad;
  float x = d * 5.33;
  float a = exp(-pow(x, 1.25)) * (1.0 - smoothstep(0.75, 1.0, d));          // тяжёлый хвост вместо гауссианы: ядро то же, шлейф тянется втрое дальше и гаснет плавно
  float far = smoothstep(100.0, 700.0, dist);
  float front = mix(1.0, smoothstep(-0.05, 0.35, dot(normalize(haxis_v), normalize(-cview))), front_only);
  vec3 hot = hot_c;
  vec3 cold = cold_c;
  vec3 hc = mix(cold, hot, pow(exp(-d * d * 180.0), 0.6));                           // 180 = 45×4: радиус горячего пятна вдвое меньше при том же профиле
  ALBEDO = hc * a * mix(mix(0.55, 0.9, far), 1.0, big) * 2.0 * lit * on * gain * front;
  ALPHA = 1.0;
}"""
	m.marker_core_shader = Shader.new()
	m.marker_core_shader.code = """shader_type spatial;
render_mode unshaded;
uniform float lit = 1.0;
void fragment(){
  // сама лампа: горячий жёлто-белый центр, к краю красный; яркость выше 1, поэтому светится (bloom), а не выглядит покрашенной
  float nv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
  float h = pow(nv, 2.5);
  vec3 c = mix(vec3(1.0, 0.10, 0.03), vec3(1.0, 0.80, 0.50), h);
  ALBEDO = c * mix(0.45, 2.2 + 4.0 * h, lit);
}"""
	m.lens_shader = Shader.new()
	m.lens_shader.code = """shader_type spatial;
uniform float lit = 1.0;
void fragment(){
  ALBEDO = vec3(0.22, 0.21, 0.18); ROUGHNESS = 0.15; METALLIC = 0.2;
  float nv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
  EMISSION = vec3(1.0, 0.93, 0.78) * lit * (3.0 + 4.0 * pow(nv, 2.0));
}"""
	m.lens_halo_mat = ShaderMaterial.new(); m.lens_halo_mat.shader = m.marker_shader
	m.lens_halo_mat.set_shader_parameter("gain", 0.12); m.lens_halo_mat.set_shader_parameter("cold_c", Vector3(1.0, 0.80, 0.45)); m.lens_halo_mat.set_shader_parameter("hot_c", Vector3(1.0, 0.97, 0.88));
	m.halo_shader = Shader.new()
	m.halo_shader.code = """shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never, fog_disabled;
instance uniform float pw = 0.0;
varying float dist;
void vertex(){
  dist = length(MODEL_MATRIX[3].xyz - CAMERA_POSITION_WORLD);
  VERTEX *= clamp(dist * 0.008 / 2.0, 0.3, 14.0);                                  // на экране ~5 px, но не больше 14 радиусов (около 28 единиц)
}
void fragment(){
  float nv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
  float a = pow(nv, 2.2);                                                            // мягкий круг без края шара
  float far = smoothstep(150.0, 700.0, dist);                                        // вблизи (где видны сами моторы) ореола нет
  float fl = 0.85 + 0.15 * sin(TIME * 33.0 + dist * 0.01);
  ALBEDO = vec3(0.30, 0.55, 1.0) * a * pw * far * 2.6 * fl;
  ALPHA = 1.0;
}"""
	m.halo_mat = ShaderMaterial.new(); m.halo_mat.shader = m.halo_shader
	m.blade_shader = Shader.new()
	m.blade_shader.code = """shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform float power = 0.0;
uniform float run = 1.0;
instance uniform vec3 ctr = vec3(0.0);
instance uniform vec3 axis = vec3(0.0, 0.0, 1.0);
instance uniform float rad_g = 0.0;
instance uniform float t_lo = 0.0;
instance uniform float t_hi = 1.0;
varying vec3 lp;
varying vec3 ln;
void vertex(){ lp = VERTEX; ln = NORMAL; }
void fragment(){
  // свет ядра на стенках и дне лопастей, как настоящее освещение: сильнее у ядра, по мере удаления слабеет и холоднеет, грани, повёрнутые от ядра, остаются тёмными
  if (rad_g < 0.0001) discard;
  vec3 a = normalize(axis);
  vec3 d = lp - ctr;
  float t = dot(d, a);
  float r = length(d - a * t) / rad_g;
  vec3 src = ctr + a * (t_lo * 0.35);                                                // условный источник света в ядре
  vec3 toL = src - lp;
  float dist = length(toL) / rad_g;
  float lam = clamp(dot(normalize(ln), normalize(toL)), 0.0, 1.0);
  float ring = smoothstep(0.5, 0.7, r) * (1.0 - smoothstep(1.3, 1.45, r));        // кольцо лопастей вокруг ядра, наружные стенки корпуса сюда не попадают
  float atten = 1.0 / (1.0 + 3.0 * dist * dist);
  float fade = 1.0 - smoothstep(0.6, 1.5, dist);                                     // у внешнего конца свет сходит на нет
  vec3 rdir = normalize(d - a * t + vec3(0.0001));
  float outw = 1.0 - smoothstep(0.15, 0.55, dot(normalize(ln), rdir));               // наружные стенки корпуса мотора не светим
  float k = pow(lam, 0.7) * atten * fade * ring * 3.0;
  float amb = atten * fade * ring * outw * 1.7;                                      // грани в тени ядра (прожилки между лопастями) тоже светятся, но глубоким холодным синим
  vec3 c = mix(vec3(0.60, 0.95, 1.0), vec3(0.0, 0.20, 0.95), smoothstep(0.1, 1.1, dist));   // у ядра горячий голубой, дальше холодный синий
  float flick = 0.85 + 0.07 * sin(TIME * (2.0 + power * 20.0)) + 0.08 * sin(TIME * 41.0 + 0.7) + 0.05 * sin(TIME * 23.7 + 1.3);      // свет на лопастях заметно дрожит вместе с диском
  ALBEDO = (c * k + vec3(0.0, 0.14, 0.95) * amb) * (1.8 + power * 3.5) * flick * run;
  ALPHA = 1.0;
}"""
	m.core_shader = Shader.new()
	m.core_shader.code = """shader_type spatial;
render_mode unshaded, cull_disabled;
uniform float power = 0.0;
uniform float run = 1.0;
instance uniform vec3 ctr = vec3(0.0);
instance uniform vec3 axis = vec3(0.0, 0.0, 1.0);
instance uniform float rad = 0.0;
varying vec3 lp;
void vertex(){ lp = VERTEX; }
float h31(vec3 p){ p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float vnoise(vec3 x){
  vec3 i = floor(x); vec3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(h31(i), h31(i + vec3(1,0,0)), f.x), mix(h31(i + vec3(0,1,0)), h31(i + vec3(1,1,0)), f.x), f.y),
             mix(mix(h31(i + vec3(0,0,1)), h31(i + vec3(1,0,1)), f.x), mix(h31(i + vec3(0,1,1)), h31(i + vec3(1,1,1)), f.x), f.y), f.z);
}
float ember(vec3 p, float rate){                                                    // «тлеющий уголёк»: два случайных поля плавно перетекают друг в друга на месте, без бегущих волн
  float ti = TIME * rate; float a = floor(ti); float b = smoothstep(0.0, 1.0, fract(ti));
  return mix(vnoise(p + a * vec3(7.1, 3.3, 5.7)), vnoise(p + (a + 1.0) * vec3(7.1, 3.3, 5.7)), b);
}
void fragment(){
  // гладкий яркий голубой диск (как дефлектор на кадрах из кино): плоский рисунок вокруг оси мотора, а не объёмный шар; лучи рисуют лопасти, а не само ядро;
  // яркость выше 1, поэтому свечение (glow) даёт ореол вокруг диска; рисунок неподвижный, только общее лёгкое «дыхание»
  float nv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
  float r = clamp(acos(nv) / 1.5708, 0.0, 1.0);                     // запасной вариант без геометрии: радиус по углу к взгляду
  float ang = 0.0;
  if (rad > 0.0001) {
    vec3 a = normalize(axis);
    vec3 d = lp - ctr;
    vec3 pr = d - a * dot(d, a);
    r = clamp(length(pr) / rad, 0.0, 1.0);
    vec3 t1 = normalize(abs(a.y) < 0.9 ? cross(a, vec3(0.0, 1.0, 0.0)) : cross(a, vec3(1.0, 0.0, 0.0)));
    vec3 t2 = cross(a, t1);
    ang = atan(dot(pr, t2), dot(pr, t1));
  }
  float flick = 0.95 + 0.05 * sin(TIME * (2.0 + power * 20.0));
  vec3 deep = vec3(0.30, 0.03, 0.85); vec3 mid = vec3(0.09, 0.18, 1.0); vec3 hot = vec3(0.40, 0.70, 1.0);        // край индиго (синий с заметной фиолетовой примесью)
  float s1 = smoothstep(0.1, 0.65, r);                               // центр горячий голубой -> середина яркий голубой
  float s2 = smoothstep(0.55, 1.0, r);                              // к краю глубокий синий (цвет остаётся насыщенным, потому что и яркость к краю падает)
  vec3 c = mix(hot, mid, s1);
  c = mix(c, deep, s2);
  vec3 q = (lp - ctr) / max(rad, 0.001) * 2.2;
  float e = ember(q, 0.5) * 0.6 + ember(q * 2.4 + 11.0, 0.9) * 0.4;                 // пятна жара: медленные, на месте, угасают и разгораются
  float zone = 1.0 - smoothstep(0.3, 0.62, r);                                      // тление только в самой центральной области ядра, дальше прежний градиент без изменений
  float m = mix(1.0, 0.72 + 0.56 * smoothstep(0.2, 0.8, e), zone);
  c = mix(c, vec3(0.45, 0.78, 1.0), clamp((m - 1.0) * 0.9, 0.0, 0.3));              // в разгоревшихся пятнах чуть светлее и горячее
  ALBEDO = c * (1.3 + power * 1.5) * (1.0 - 0.4 * s2) * flick * m * run;
}"""
	m.marker_lod_shader = Shader.new()                                           # дальней модели (ship_lod.gd): центры шаров записаны в вершины (CUSTOM0), а не в параметры узла
	m.marker_lod_shader.code = m.marker_shader.code.replace("instance uniform vec3 mctr = vec3(0.0);\n", "").replace("void vertex(){", "void vertex(){\n  vec3 mctr = CUSTOM0.xyz;")
	m.core_lod_shader = Shader.new()                                             # ядро мотора: относительное положение вершины и ось — в вершинах (CUSTOM0, CUSTOM1)
	m.core_lod_shader.code = m.core_shader.code.replace("instance uniform vec3 ctr = vec3(0.0);\ninstance uniform vec3 axis = vec3(0.0, 0.0, 1.0);\ninstance uniform float rad = 0.0;\nvarying vec3 lp;\nvoid vertex(){ lp = VERTEX; }", "varying vec3 lp; varying vec3 ctr; varying vec3 axis; varying float rad;\nvoid vertex(){ lp = VERTEX; ctr = CUSTOM0.xyz; axis = CUSTOM1.xyz; rad = CUSTOM1.w; }")
	if m.core_lod_shader.code == m.core_shader.code or m.marker_lod_shader.code == m.marker_shader.code: push_error("LOD: не собрались шейдеры дальней модели — изменился текст исходных шейдеров")
	m.glow_static_shader = Shader.new(); m.glow_static_shader.code = m.glow_shader.code                                          # мерцание диска остаётся и без анимации моторов
	m.core_static_shader = Shader.new(); m.core_static_shader.code = m.core_shader.code.replace("TIME", "0.0")                  # без анимации ядра («углей»)
	m.blade_static_shader = Shader.new(); m.blade_static_shader.code = m.blade_shader.code                                      # мерцание света на лопастях тоже остаётся
	m.flame_static_shader = Shader.new()
	m.flame_static_shader.code = """shader_type spatial;                         // без анимации моторов: прежний простой конус без текстур и деформации
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform float power = 0.0;
uniform float run = 1.0;
uniform vec3 col_core = vec3(0.85, 0.95, 1.0);
uniform vec3 col_edge = vec3(0.1, 0.35, 1.0);
uniform float fast = 0.0;
varying float t;
void vertex(){ t = VERTEX.y + 0.5; }
void fragment(){
  float f = 0.8;
  f = mix(f, 0.55 + 0.45 * sin(-t * 70.0), fast * 0.6);
  float edge = pow(clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 1.2);
  vec3 c = mix(col_edge, col_core, (1.0 - t) * edge);
  float flick = 0.93 + 0.07 * sin(TIME * (28.0 + fast * 24.0));
  ALBEDO = c * (1.5 + power * 3.0) * flick * run;
  ALPHA = clamp(pow(1.0 - t, 1.4) * edge * f * clamp(power * 2.5, 0.0, 1.0), 0.0, 1.0) * flick * run;
}"""
	m.core_lod_static_shader = Shader.new(); m.core_lod_static_shader.code = m.core_lod_shader.code.replace("TIME", "0.0")
	for sv in [[m.core_static_shader, m.core_shader], [m.flame_static_shader, m.flame_shader], [m.core_lod_static_shader, m.core_lod_shader]]:
		if (sv[0] as Shader).code == (sv[1] as Shader).code: push_error("GFX: статичный вариант мотора не собрался — изменился текст исходного шейдера")

