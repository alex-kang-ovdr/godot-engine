// BallSimulator · 60 Hz, metres, +Y up. Single-precision storage for both Godot and Wasm.
#ifdef __wasm__
static float root(float x) { return __builtin_sqrtf(x); }
#else
#include <cmath>
static float root(float x) { return std::sqrt(x); }
#endif
struct Vec {
    float x,y,z;
    Vec operator+(Vec b) const { return {x+b.x,y+b.y,z+b.z}; }
    Vec operator-(Vec b) const { return {x-b.x,y-b.y,z-b.z}; }
    Vec operator*(float k) const { return {x*k,y*k,z*k}; }
    Vec cross(Vec b) const { return {y*b.z-z*b.y,z*b.x-x*b.z,x*b.y-y*b.x}; }
    float length() const { return root(x*x+y*y+z*z); }
};

namespace {
constexpr float dt = 1.f/60, radius = .033f, rpm_to_rad = .104719755f;
constexpr Vec up{0,1,0};

// ApplyMagnusForce의 유효 각속도와 선속도 외적에 테니스의 속도 비례 가중치를 적용한다.
void integrate(Vec &v, Vec &rpm) {
    const Vec initial = v;
    const float speed = v.length();
    v = v + initial*(-.045f*speed*dt) - up*(9.8f*dt);
    if (rpm.length()>100.f) {
        const Vec omega = rpm*(-rpm_to_rad);
        const float weight = .00001f*speed/rpm_to_rad;
        v = v + omega.cross(initial)*(weight*dt);
        rpm = rpm*.98f;
    }
}

// ApplyFrictionSolver의 구-평면 접촉. 질량으로 나눈 임펄스와 코트 전용 회전 전달 계수.
void bounce(Vec &v, Vec &rpm) {
    constexpr float restitution = .835f, friction = .85f;
    constexpr float roll = .85f, transfer = 100.f*1.2f*.8f*roll;
    constexpr float spin_to_speed = .8f*.29f*.01f;
    constexpr float inverse_inertia = (roll/(transfer*spin_to_speed)-1)/(radius*radius);
    const float normal_impulse = -(1+restitution)*v.y;
    v = v + up*normal_impulse;
    const Vec contact = up*(-radius);
    const Vec omega = rpm*(-1.f/(transfer*radius));
    const Vec slip = v - up*v.y + omega.cross(contact);
    const float speed = slip.length();
    float impulse = speed*roll/(1+inverse_inertia*radius*radius);
    if (impulse>friction*normal_impulse) impulse = friction*normal_impulse;
    const Vec delta = slip*(-impulse/(speed>1.e-7f ? speed : 1.f));
    v = Vec{v.x*roll,v.y,v.z*roll} + delta;
    const Vec torque = contact.cross(delta);
    rpm = rpm*.2f + (omega + torque*(1.f/(radius*radius*transfer*spin_to_speed)))*(-transfer*radius);
}
}

extern "C" int simulate_ball(Vec *path, Vec p, Vec v, Vec rpm) {
    path[0] = p;
    int bounces = 0;
    for (int i=1;i<260;++i) {
        const Vec old = p;
        integrate(v,rpm);
        p = p + v*dt;
        if ((old.z>0 && p.z<=0) || (old.z<0 && p.z>=0)) {
            const Vec net = old + (p-old)*(-old.z/(p.z-old.z));
            const float h = .914f+.156f*(net.x<0 ? -net.x : net.x)/6.325f;
            if (net.y<h-radius) { path[i] = net; return i+1; }
            if (net.y<=h+radius) { v = v*.82f; v.y = 1.1f; }
        }
        if (p.y<=radius+.0002f && v.y<0) {
            float t = (old.y-radius)/(old.y-p.y);
            p = old+(p-old)*(t<0 ? 0 : t>1 ? 1 : t);
            p.y = radius;
            path[i] = p;
            if (++bounces==2) return i+1;
            bounce(v,rpm);
        }
        path[i] = p;
    }
    return 260;
}

#ifdef __wasm__
static Vec buffer[260];
extern "C" Vec *ball_buffer() { return buffer; }
extern "C" int ball_path(float x,float y,float z,float vx,float vy,float vz,float wx,float wy,float wz) {
    return simulate_ball(buffer,{x,y,z},{vx,vy,vz},{wx,wy,wz});
}
#endif
