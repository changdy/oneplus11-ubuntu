// SPDX-License-Identifier: GPL-2.0-only
// MIPI RAW10 decoder. Input must be a verified single frame.
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>
#include <string>
#include <fstream>
#include <cstdio>
#include <stdexcept>
using namespace std;
using u8=unsigned char;
struct Lens {const char* key; int w,h,pitch,r,rotation;};
const Lens lenses[]={{"imx890",4096,3072,5120,0,90},{"s5k3p9",2304,1728,2880,1,270},{"imx581",4000,3000,5008,0,90},{"imx709",3136,2352,3920,0,90}};
void check(bool b){if(!b)throw runtime_error("frame verification");}
int main(int argc, char **argv) {
    if(argc<3) return 2;
    string root=string(argv[1])+"/", key=argv[2];
    const auto *l=find_if(begin(lenses),end(lenses),[&](auto &p){return key==p.key;});
    check(l!=end(lenses));
    int w=l->w,h=l->h, pitch=l->pitch;
    bool test=argc>=4 && string(argv[3])=="test";
    int rp=argc>=4&&!test?stoi(argv[3]):l->r;
    int rot=argc>=5?stoi(argv[4]):l->rotation;
    check(rp>=0 && rp<4 && (rot==0||rot==90||rot==180||rot==270));
    int bp=rp^3, g1=rp^1,g2=rp^2;
    vector<u8> buf(pitch*h);
    if(test){
        for(int y=0;y<h;++y)for(int x=0;x<w;x+=4){
            auto p=&buf[y*pitch+x/4*5];
            for(int i=0;i<4;i++){
                int val=64+((x+i+7*y)%912);
                p[i]=val>>2;
                p[4]|=(val&3)<<(2*i);
            }
        }
    }else{
        ifstream f(root+key+".raw",ios::binary|ios::ate);
        check(f && f.tellg()==(int)buf.size());f.seekg(0);
        check(!!f.read((char*)buf.data(),buf.size()));
    }
    vector<float> raw(w*h);
    int hist[4][1024]={};
    double sum[4]={}, delta[2]={};
    for(int y=0;y<h;y++){
        for(int x=0;x<w;x+=4){
            auto p=&buf[y*pitch+x/4*5];
            for(int i=0;i<4;i++){
                int val=(p[i]<<2)|((p[4]>>(2*i))&3),c=(y&1)*2+(i&1);
                if(test)check(val==64+((x+i+7*y)%912));
                hist[c][val]++;
                sum[c]+=val;
                raw[y*w+x+i]=val-64;
            }
        }
        for(int x=w*5/4;x<pitch;x++)check(buf[y*pitch+x]==0);
    }
    auto quant=[&](int c,double q){int n=q*(w*h/4);for(int i=0;i<1024;i++){n-=hist[c][i];if(n<=0)return i;}return 1023;};
    printf("%s %dx%d pitch=%d\n",key.c_str(),w,h,pitch);
    for(int c=0;c<4;c++)printf("phase%d mean=%.2f p01=%d p50=%d p90=%d p99=%d p999=%d sat=%.3f%%\n",c,4*sum[c]/(w*h),quant(c,.01),quant(c,.5),quant(c,.90),quant(c,.99),quant(c,.999),400.*hist[c][1023]/(w*h));
    for(int y=0;y<h;y+=2)for(int x=0;x<w;x+=2){
        float *p=&raw[y*w+x];
        delta[0]+=abs(p[0]-p[w+1]);
        delta[1]+=abs(p[1]-p[w]);
    }
    printf("diag differences=%.3f, %.3f\n",delta[0]*4/(w*h),delta[1]*4/(w*h));
    float gains[4]={1,1,1,1};
    float green=0.5f*(quant(g1,.98)+quant(g2,.98))-64;
    if(green>8){
        for(int c=0;c<4;c++){
            double mid=0.5*(quant(g1,.80)+quant(g2,.80))-64;
            double ratio=green/max(1,quant(c,.98)-64);
            if(mid>5)ratio=pow(ratio,0.65)*pow(mid/max(1,quant(c,.8)-64),0.35);
            gains[c]=clamp(ratio,0.5,3.8);
        }
    }
    if(argc>=7){gains[rp]=stof(argv[5]);gains[bp]=stof(argv[6]);}
    float white=clamp(0.5f*(quant(g1,.997)+quant(g2,.997))-64,28.f,959.f);
    if(argc>=8)white=stof(argv[7]);
    printf("R=%d B=%d white=%.1f gains %.3f %.3f %.3f %.3f rotate=%d\n",rp,bp,white,gains[0],gains[1],gains[2],gains[3],rot);
    for(int y=0;y<h;y++)for(int x=0;x<w;x++)raw[y*w+x]*=gains[(y&1)*2+(x&1)];
    vector<u8> rgb(w*h*3);
    float curve[8192];
    for(int i=0;i<8192;i++) {
        float v=i/4096.f;
        float t=v*1.65f/(1+v*.72f);
        curve[i]=255*clamp(t<=.0031308f ? t*12.92f:1.055f*powf(t,1.f/2.4f)-.055f,0.f,1.f);
    }
    auto encode=[&](float v){return (u8)roundf(curve[clamp((int)(v*4096/white),0,8191)]);};
    for(int y=0;y<h;y++)for(int x=0;x<w;x++){
        int c=(y&1)*2+(x&1),k=w*y+x;
        int xl=x? -1:1,xr=x==w-1? -1:1,yt=y? -w:w,yb=y==h-1? -w:w;
        auto p=&raw[k];
        float H=(p[xl]+p[xr])*.5f, V=(p[yt]+p[yb])*.5f;
        float D=(p[xl+yt]+p[xr+yt]+p[xl+yb]+p[xr+yb])*.25f;
        float r,g,b;
        if(c==rp||c==bp){
            r=c==rp?p[0]:D;b=c==bp?p[0]:D;
            float dh=abs(p[xl]-p[xr])+6, dv=abs(p[yt]-p[yb])+6;
            g=(H*dv+V*dh)/(dh+dv);
        }else{
            g=p[0];r=c==g1?H:V;b=c==g1?V:H;
        }
        int o=rot==90?x*h+(h-1-y):rot==270?(w-1-x)*h+y:rot==180?w*h-1-k:k;
        rgb[3*o]=encode(r);rgb[3*o+1]=encode(g);rgb[3*o+2]=encode(b);
    }
    if(test)printf("PASS packed, padding, demosaic and rotation %s\n",l->key);
    else {
        ofstream f(root+key+".rgb",ios::binary);
        check(!!f.write((char*)rgb.data(),rgb.size()));
        ofstream(root+key+".dim")<< (rot%180?h:w)<<" "<<(rot%180?w:h);
    }
}
