#ifndef KV_TITLE_GLSL
#define KV_TITLE_GLSL
#include "/lib/view.glsl"

// 5x6 geometric bitmap glyphs packed into 30 bits (row 0 = top, bit 4 = left).
uint titleGlyph(int ch) {
    if(ch==1)  return 17u|(18u<<5u)|(28u<<10u)|(18u<<15u)|(17u<<20u)|(17u<<25u); // K
    if(ch==2)  return 14u|(17u<<5u)|(17u<<10u)|(31u<<15u)|(17u<<20u)|(17u<<25u); // A
    if(ch==3)  return 17u|(17u<<5u)|(17u<<10u)|(17u<<15u)|(10u<<20u)|( 4u<<25u); // V
    if(ch==4)  return 14u|(17u<<5u)|(17u<<10u)|(17u<<15u)|(17u<<20u)|(14u<<25u); // O
    if(ch==5)  return 30u|(17u<<5u)|(17u<<10u)|(30u<<15u)|(18u<<20u)|(17u<<25u); // R
    if(ch==6)  return 17u|(10u<<5u)|( 4u<<10u)|( 4u<<15u)|(10u<<20u)|(17u<<25u); // X
    if(ch==7)  return 31u|(16u<<5u)|(30u<<10u)|(16u<<15u)|(16u<<20u)|(31u<<25u); // E
    if(ch==8)  return 16u|(16u<<5u)|(16u<<10u)|(16u<<15u)|(16u<<20u)|(31u<<25u); // L
    if(ch==9)  return 15u|(16u<<5u)|(16u<<10u)|(23u<<15u)|(17u<<20u)|(15u<<25u); // G
    if(ch==10) return 14u|( 4u<<5u)|( 4u<<10u)|( 4u<<15u)|( 4u<<20u)|(14u<<25u); // I
    if(ch==11) return 15u|(16u<<5u)|(14u<<10u)|( 1u<<15u)|( 1u<<20u)|(30u<<25u); // S
    if(ch==12) return 17u|(17u<<5u)|(31u<<10u)|(17u<<15u)|(17u<<20u)|(17u<<25u); // H
    if(ch==13) return 30u|(17u<<5u)|(17u<<10u)|(17u<<15u)|(17u<<20u)|(30u<<25u); // D
    return 0u;
}

int mainTitleChar(int i) {
    // "KAVORA VOXEL"
    const int s[12]=int[12](1,2,3,4,5,2,0,3,4,6,7,8);
    return (i>=0 && i<12) ? s[i] : 0;
}

int subTitleChar(int i) {
    // "VOXEL GI SHADER"
    const int s[15]=int[15](3,4,6,7,8,0,9,10,0,11,12,2,13,7,5);
    return (i>=0 && i<15) ? s[i] : 0;
}

bool glyphBit(uint bits,ivec2 cell) {
    if(cell.x<0 || cell.x>=5 || cell.y<0 || cell.y>=6) return false;
    uint bit=uint((5-cell.y)*5+(4-cell.x));
    return ((bits>>bit)&1u)!=0u;
}

vec3 overlayTitle(vec3 c,vec2 coord,float t) {
    float aspect=viewWidth/max(viewHeight,1.);
    vec2 p=(coord-vec2(.5,.54))*vec2(aspect,1.);

    // Gentle localized vignette behind the title band so letters read cleanly over any sky.
    float bandFade=smoothstep(0.,.55,t)*(1.-smoothstep(4.2,5.15,t));
    float backdrop=exp(-dot(p*vec2(1.9,6.2),p*vec2(1.9,6.2)))*.34*bandFade;
    c*=1.-backdrop;

    // 1. Main title: "KAVORA VOXEL" (12 chars, 6-voxel pitch -> 71 voxels wide, 6 tall).
    const float cellSize=.0115;
    vec2 gPos=p/cellSize+vec2(35.5,1.2);
    vec2 gCell=floor(gPos);
    vec2 gFrac=fract(gPos)-.5;
    int col=int(gCell.x), row=int(gCell.y);
    if(col>=0 && col<71 && row>=0 && row<6) {
        int charIdx=col/6;
        int localX=col-charIdx*6;
        uint bits=titleGlyph(mainTitleChar(charIdx));
        if(localX<5 && glyphBit(bits,ivec2(localX,row))) {
            float xNorm=float(col)/71.;
            float yNorm=float(row)/6.;
            float rnd=hash12(gCell+vec2(13.7,41.3));
            float appear=.15+xNorm*.62+rnd*.42;
            float leave=3.55+yNorm*.42+hash12(gCell+vec2(71.1,9.4))*.62;

            float inT=clamp((t-appear)/.28,0.,1.);
            float outT=clamp((leave-t)/.35,0.,1.);
            float alive=smoothstep(0.,1.,inT)*smoothstep(0.,1.,outT);
            if(alive>.001) {
                // Voxel pops in and shrinks out inside its cell with a subtle beveled edge.
                float scale=.28+.72*alive;
                float d=max(abs(gFrac.x),abs(gFrac.y))/scale;
                float voxelMask=1.-smoothstep(.39,.47,d);
                float bevel=.86+.14*(1.-d*1.8);

                // Ignition flash on arrival + diagonal prism light sweep in the middle.
                float ignite=exp(-9.*max(0.,t-appear))*step(appear,t);
                float dissolveSpark=exp(-12.*max(0.,t-(leave-.32)))*step(leave-.32,t)*.55;
                float sweepPos=(t-1.65)*1.15;
                float sweep=exp(-28.*pow(xNorm-yNorm*.18-sweepPos,2.))*smoothstep(1.3,1.8,t)*(1.-smoothstep(3.1,3.6,t));

                vec3 baseCol=mix(vec3(.92,.97,1.),vec3(1.,.94,.84),xNorm*.45);
                vec3 sparkCol=mix(vec3(.25,.95,.82),vec3(1.,.82,.42),rnd);
                vec3 voxCol=baseCol*bevel+sparkCol*(ignite*.95+dissolveSpark)+vec3(1.,.96,.88)*sweep*.65;

                // Subtle outer halo inside the cell gap.
                float halo=(1.-smoothstep(.35,.55,d))*.28*alive;
                c=mix(c,clamp(voxCol,0.,1.),voxelMask*alive);
                c+=sparkCol*halo*(.35+ignite+sweep);
            }
        }
    }

    // 2. Thin luminous horizontal divider expanding from center.
    float lineIn=smoothstep(.45,1.25,t);
    float lineOut=1.-smoothstep(3.7,4.55,t);
    float lineHalf=.34*lineIn;
    float lineY=abs(p.y+.036);
    float lineX=1.-smoothstep(lineHalf-.04,lineHalf,abs(p.x));
    float lineMask=exp(-lineY*620.)*lineX*lineIn*lineOut;
    vec3 lineCol=mix(vec3(.38,.92,.85),vec3(1.,.92,.78),abs(p.x)*2.4);
    c+=lineCol*lineMask*.72;

    // 3. Subtitle: "VOXEL GI SHADER" (15 chars, 7-voxel pitch -> 104 voxels wide, 6 tall).
    float subAlpha=smoothstep(.95,1.65,t)*(1.-smoothstep(3.55,4.35,t));
    if(subAlpha>.001) {
        const float subCell=.0042;
        vec2 sPos=(p+vec2(0.,.074))/subCell+vec2(52.,3.);
        vec2 sCell=floor(sPos);
        vec2 sFrac=fract(sPos)-.5;
        int sc=int(sCell.x), sr=int(sCell.y);
        if(sc>=0 && sc<104 && sr>=0 && sr<6) {
            int cIdx=sc/7;
            int lx=sc-cIdx*7;
            uint sbits=titleGlyph(subTitleChar(cIdx));
            if(lx<5 && glyphBit(sbits,ivec2(lx,sr))) {
                float sm=1.-smoothstep(.38,.48,max(abs(sFrac.x),abs(sFrac.y)));
                c=mix(c,vec3(.86,.93,.98),sm*subAlpha*.82);
            }
        }
    }

    return clamp(c,0.,1.);
}
#endif
