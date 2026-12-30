# generates uop.mem (2048 x 107 bits), mainctrl.mem (256 x 32) and prog*.mem for the R8032 core (needs gen_z80_rom.py in the same folder)
# uop format, bits 0-79: [4:0] alu [6:5] sz(0..2 = 8/16/32; 3 = alias of 32) [7] use_imm [8] rd [9] wr [10] wren [11] br [14:12] cond [15] rel [16] fwe
#   [17] dF [18] aF [19] bF [20] fpos [26:21] dI [32:27] aI [38:33] bI [41:39] ioff [43:42] isz [44] sext [45] exx [46] exaf [47] aD
#   [48] hb (writes high byte) [49] more [50] io_rd [51] io_wr [62:52] nxt [63] immz [64] bsrc [65] bpcn [66] tabs [67] zx [69:68] fmode (block flags)
#   [70] tself (target = PC of the instruction itself) [71] cmix (cond = PV and not-Z) [72] ashr8 (operand A = A>>8, for B) [73] keepc [76:74] misc [77] crd [78] cra
#   [79] immc (constant immediate = -(1<<isz): used by PUSH/CALL to address [SP-n] BEFORE changing SP).   Bits 80-94: see gen_z80_rom.py; 95-105: gen_r32_rom.py (106 free).
import sys
F=dict(alu=0,sz=2,use_imm=0,rd=0,wr=0,wren=0,br=0,cond=0,rel=0,fwe=0,dF=0,aF=0,bF=0,fpos=0,dI=0,aI=0,bI=0,ioff=0,isz=0,sext=0,exx=0,exaf=0,aD=0,
       hb=0,more=0,crd=0,cra=0,iord=0,iowr=0,nxt=0,immz=0,bsrc=0,bpcn=0,tabs=0,zx=0,fmode=0,tself=0,cmix=0,ashr8=0,keepc=0,misc=0,immc=0)
POS=dict(alu=0,sz=5,use_imm=7,rd=8,wr=9,wren=10,br=11,cond=12,rel=15,fwe=16,dF=17,aF=18,bF=19,fpos=20,dI=21,aI=27,bI=33,ioff=39,isz=42,sext=44,exx=45,exaf=46,aD=47,
         hb=48,more=49,crd=77,cra=78,iord=50,iowr=51,nxt=52,immz=63,bsrc=64,bpcn=65,tabs=66,zx=67,fmode=68,tself=70,cmix=71,ashr8=72,keepc=73,misc=74,immc=79)
def uop(**k):
    d=dict(F); d.update(k); v=0
    for n,x in d.items(): v|=x<<POS[n]
    return v
ALU=dict(ADD=0,SUB=2,INC=8,DEC=9)
SP=11; TMP=13   # register-file indices: 11 = SP, 12 = temporary T2, 13 = temporary
uops=[0]*2048; lens=[1]*256; chain_next=[1024]
def put(addr,u): uops[addr]=u
def chain(base,ulist):
    # ulist: list of dicts; the first goes in 'base', the others in 1024+ (linked by nxt)
    addrs=[base]+[chain_next[0]+i for i in range(len(ulist)-1)]
    chain_next[0]+=len(ulist)-1
    for i,k in enumerate(ulist):
        k=dict(k)
        if i<len(ulist)-1: k['more']=1; k['nxt']=addrs[i+1]
        put(addrs[i],uop(**k))
# The main page (0-255), the CB page and DD/FD come from gen_z80_rom.py (real Z80); here stay the ED page, the blocks, I/O and the interrupt chains.
# (Until REV35 the main page was a TEST encoding: LDI, 3-operand ADD, LD, ST, ADDI, JR, JRNZ.)
SPDEC=lambda: dict(alu=ALU['ADD'],use_imm=1,immc=1,isz=1,wren=1,dI=SP,aI=SP,sz=1)                  # SP := SP - 2

# ---- Z80 block instructions (ED A0..BB): index 256+id, ids 275..290 ----
HL,DE,BC,AX=3,2,1,0
def blk(eid,kind,dirn,rep):
    inc=ALU['INC'] if dirn=='i' else ALU['DEC']
    ld=dict(rd=1,wren=1,dI=TMP,aI=HL,immz=1,sz=0,zx=1)
    st=dict(wr=1,aI=DE,immz=1,bI=TMP,sz=0)
    stH=dict(wr=1,aI=HL,immz=1,bI=TMP,sz=0)
    adj=lambda r: dict(alu=inc,wren=1,dI=r,aI=r,aD=1,sz=1)
    decb=dict(alu=ALU['DEC'],wren=1,dI=BC,aI=BC,aD=1,sz=0,hb=1,ashr8=1,fwe=1)
    if kind=='ld':   seq=[ld,st,adj(HL),adj(DE),dict(alu=ALU['DEC'],wren=1,dI=BC,aI=BC,aD=1,sz=1,fwe=1,fmode=3)]; br=dict(br=1,cond=5,tself=1,aI=63)
    elif kind=='cp': seq=[ld,dict(alu=7,aI=AX,bI=TMP,sz=0,fwe=1,fmode=2),adj(HL),dict(alu=ALU['DEC'],wren=1,dI=BC,aI=BC,aD=1,sz=1,fwe=1,fmode=1)]; br=dict(br=1,cmix=1,tself=1,aI=63)
    elif kind=='in': seq=[dict(iord=1,wren=1,dI=TMP,aI=BC,immz=1,sz=0,zx=1),stH,adj(HL),decb]; br=dict(br=1,cond=2,tself=1,aI=63)
    else:            seq=[ld if False else dict(rd=1,wren=1,dI=TMP,aI=HL,immz=1,sz=0,zx=1),decb,adj(HL),dict(iowr=1,aI=BC,immz=1,bI=TMP)]; br=dict(br=1,cond=2,tself=1,aI=63)
    if rep: seq=seq+[br]
    if eid==283: seq=[dict(k,keepc=1) for k in seq]   # REV14: LDIR uops marked (u[73]) for the native word mode (r8032_core_min.v, wm)
    chain(256+eid,seq)
ids=[(275,'ld','i',0),(276,'cp','i',0),(277,'in','i',0),(278,'out','i',0),(279,'ld','d',0),(280,'cp','d',0),(281,'in','d',0),(282,'out','d',0),
     (283,'ld','i',1),(284,'cp','i',1),(285,'in','i',1),(286,'out','i',1),(287,'ld','d',1),(288,'cp','d',1),(289,'in','d',1),(290,'out','d',1)]
for e,k,d,r in ids: blk(e,k,d,r)
# ED (index 256+id): LDW rr,nn (redefined by gen_r32_rom.py)
uops[256+76]=uop(use_imm=1,wren=1,dF=1,aI=63,sz=1,ioff=3,isz=1,fpos=1)

chain(256+259,[dict(iord=1,wren=1,dI=TMP,aI=BC,immz=1,sz=0,zx=1),dict(alu=5,use_imm=1,immz=1,aI=TMP,sz=0,fwe=1,keepc=1)])   # IN F,(C): so flags
chain(256+260,[dict(iowr=1,aI=BC,immz=1,bI=63)])                                                                                   # OUT (C),0
# ---- IN r,(C) / OUT (C),r (ED 40..79): data; flags of IN r,(C) not yet implemented ----
REGS={'B':(1,1,211),'C':(1,0,219),'D':(2,1,227),'E':(2,0,235),'H':(3,1,243),'L':(3,0,251),'A':(0,0,267)}
for n,(rg,hi,eid) in REGS.items():
    chain(256+eid,[dict(iord=1,wren=1,dI=rg,aI=BC,immz=1,sz=0,hb=hi),dict(alu=5,use_imm=1,immz=1,aI=rg,ashr8=hi,sz=0,fwe=1,keepc=1)])
    if hi: chain(256+eid+1,[dict(alu=ALU['ADD'],use_imm=1,immz=1,wren=1,dI=TMP,aI=rg,ashr8=1,sz=0,zx=1),dict(iowr=1,aI=BC,immz=1,bI=TMP)])
    else:  chain(256+eid+1,[dict(iowr=1,aI=BC,immz=1,bI=rg)])

# ---- interrupts: EI/DI, IM 0/1/2, RETI/RETN, LD I,A / LD A,I, interrupt entry (chains 600/601) ----
for eid,m in ((217,0),(225,0),(249,0),(257,0),(233,1),(265,1),(241,2),(273,2)): put(256+eid,uop(misc=4+m))
for eid in (216,224,232,240,248,256,264,272):
    chain(256+eid,[dict(rd=1,wren=1,dI=TMP,aI=SP,immz=1,sz=1,zx=1),dict(alu=ALU['INC'],wren=1,dI=SP,aI=SP,aD=1,sz=1),dict(alu=ALU['INC'],wren=1,dI=SP,aI=SP,aD=1,sz=1),
                   dict(br=1,cond=0,aI=TMP,immz=1,misc=3)])
put(256+218,uop(alu=ALU['ADD'],use_imm=1,immz=1,wren=1,dI=14,aI=0,sz=0,zx=1))     # LD I,A
chain(256+234,[dict(alu=ALU['ADD'],use_imm=1,immz=1,wren=1,dI=0,aI=14,sz=0),dict(alu=5,use_imm=1,immz=1,aI=14,sz=0,fwe=1,keepc=1,misc=7)])   # LD A,I: data + flags (S,Z from I; H=N=0; PV=IFF2; C kept)

# ---- EXINI (ED 09, id 291: undoes EXX and EX AF,AF'); EXX (D9) and EX AF,AF' (08) are in gen_z80_rom.py ----
put(256+291,uop(exx=1,exaf=1))     # EXINI: sw_main <= 0 (main group active, as after reset)
# ---- MFCR (ED 0A n: AX <- CR[n]) and MTCR (ED 0C n: CR[n] <- AX); CR n = bank index 32+n: 8 tcmp, 9 vec, 10 ie, 11 cause, 12 address, 13 EPC, 14 MMU, 15 root, 16 TLB-VA, 17 control ----
put(256+292,uop(alu=ALU['ADD'],use_imm=1,immz=1,wren=1,dI=0,cra=1,sz=2))
put(256+293,uop(alu=ALU['ADD'],use_imm=1,immz=1,wren=1,crd=1,aI=0,sz=2))
IRQ_PUSH=[dict(wr=1,aI=SP,immc=1,isz=1,bpcn=1,sz=1),SPDEC()]      # pushes the PC at [SP-2] and then updates SP (fault on the stack: SP intact)
chain(600,IRQ_PUSH+[dict(br=1,cond=0,aI=63,tabs=1,ioff=1,isz=1)])                                   # IM 0/1: PC pushed, jumps to 0038h
chain(601,[dict(rd=1,wren=1,dI=TMP,aI=63,ioff=1,isz=1,sz=1,zx=1)]+IRQ_PUSH+[dict(br=1,cond=0,aI=TMP,immz=1)])   # IM 2: reads the vector [I:FF] into TMP BEFORE pushing (a fault on it does not change state); the 16-bit read crosses the word (2 transactions)

# ---- ED 26 family (3rd byte: size[7:6] 00=B 01=W 10=L; 11=Q was removed): CPL x = size,001,x ; NEG x = size,x,001. B/W/L = ids CPL 294/169/170, NEG 295/172/173 ----
# CPLB/NEGB do not accept register A (AX): the Z80 already has CPL and NEG for A. NEGB s: A <- 0 - s (fixed destination AX, source s)
for szc,(ci,ni) in enumerate(((294,295),(169,172),(170,173))):
    uops[256+ci]=uop(alu=11,dF=1,aD=1,wren=1,fwe=1,sz=szc,fpos=0)                          # s <- NOT s (rr em b3[2:0])
    if szc: uops[256+ni]=uop(alu=10,dF=1,aD=1,wren=1,fwe=1,sz=szc,fpos=1)                  # rr <- 0 - rr (rr em b3[5:3])
    else:   uops[256+ni]=uop(alu=10,aF=1,dI=0,wren=1,fwe=1,sz=0,fpos=0)                    # A <- 0 - s  (s em b3[5:3])
import gen_z80_rom, gen_r32_rom
livre=gen_z80_rom.aplica(uops,lens)   # real Z80: main page, CB (768+), DDCB/FDCB (1792+) and the Z80 ED ones that were missing
livre=gen_r32_rom.aplica(uops,livre) # R8032 16/32-bit integer instructions (ED page)
# Also privileged in the Z80 (bit 102 on the 1st uop; only has effect in USER MODE, which MSX software never uses): I/O and interrupt control.
#   main page: DI, EI, OUT (n),A, IN A,(n) | ED page: IN r,(C), OUT (C),r, IM n, LD I,A, INI/IND/INIR/INDR, OUTI/OUTD/OTIR/OTDR
for _op in (0xF3,0xFB,0xD3,0xDB): uops[_op]|=1<<102
for _op in [x for x in range(0x40,0x80) if x&7 in (0,1,6)]+[0x47,0xA2,0xA3,0xAA,0xAB,0xB2,0xB3,0xBA,0xBB]:
    uops[256+(211+_op-0x40 if _op<0x80 else {0xA2:277,0xA3:278,0xAA:281,0xAB:282,0xB2:285,0xB3:286,0xBA:289,0xBB:290}[_op])]|=1<<102
print('uop.mem: %d entries used of 2048; chains up to %d (limit 1791)'%(sum(1 for u in uops if u),livre-1))
if len(sys.argv)>1 and sys.argv[1]=='rand':    # pseudo-random content for synthesis (nothing becomes a constant)
    import random; random.seed(1)
    for i in range(2048): uops[i]=random.getrandbits(106)
    for i in range(256): lens[i]=random.randint(1,13)
open('uop.mem','w').write('\n'.join('%027x'%u for u in uops)+'\n')
open('mainctrl.mem','w').write('\n'.join('%08x'%l for l in lens)+'\n')
def wimg(mem,name):   # R8032: 4 KB test memory as 1024 32-bit words (little endian)
    mem=mem+[0]*(4096-len(mem))
    open(name,'w').write('\n'.join('%08x'%sum(mem[i*4+k]<<(8*k) for k in range(4)) for i in range(1024))+'\n')
def words(prog,name): wimg(list(prog),name)
# main program (tb_core, tb_cpu_gov, tb_sys), now in real Z80: sums 5+4+3+2+1 in DE, writes E at 40h,48h,...,60h; at the end A = (60h) = 15
#   0000 LD BC,5 / LD DE,0 / LD HL,40h   0009 EX DE,HL / ADD HL,BC / EX DE,HL / LD (HL),E / LD A,L / ADD A,8 / LD L,A / DEC C / JR NZ,0009
#   0014 LD A,(0060h)   0017 JR $
words([0x01,0x05,0x00, 0x11,0x00,0x00, 0x21,0x40,0x00, 0xEB, 0x09, 0xEB, 0x73, 0x7D, 0xC6,0x08, 0x6F, 0x0D, 0x20,0xF5, 0x3A,0x60,0x00, 0x18,0xFE],'prog.mem')
# sequence program: LD SP,0F00h ; CALL 20h ; JR $ ; subroutine at 20h
P=[0]*0x40
def at(a,b): P[a:a+len(b)]=b
at(0x00,[0x31,0x00,0x0F, 0x0E,0x11, 0xCD,0x20,0x00, 0x18,0xFE])      # LD SP,0F00h ; LD C,11h ; CALL 20h ; loop at 8
at(0x20,[0x1E,0x22, 0xD5, 0x2E,0x33, 0xE5, 0xC1, 0xE1, 0x3E,0x41, 0xD3,0x77, 0xDB,0x78, 0xC9])   # LD E,22h ; PUSH DE ; LD L,33h ; PUSH HL ; POP BC ; POP HL ; LD A,41h ; OUT (77h),A ; IN A,(78h) ; RET
words(P,'prog_seq.mem')
# REV15: the extensions use the NF format (nfmap.py); old 3-bit register code -> 4-bit code
import nfmap
OLD2NEW={0:1,2:2,4:3,7:0}                     # BC DE HL AX
def LDW(rr,val): return nfmap.enc(76,OLD2NEW[rr])+[val&255,val>>8]
def LDWn(c,val): return nfmap.enc(76,c)+[val&255,val>>8]        # 4-bit code
def LDLn(c,val): return nfmap.enc(88,c)+[(val>>(8*i))&255 for i in range(4)]
# 16-register program (tb_bank, REV15): AX'..HL' and R0..R7 written directly, without the old bank prefixes
P2=[]
P2+=LDWn(1,0x1234); P2+=LDWn(5,0x5678); P2+=LDWn(9,0xABCD); P2+=LDWn(14,0x2211)   # BC ; BC' ; R1 ; R6
P2+=LDLn(11,0x55667788)                                                           # R3
P2+=[0xD9]; P2+=LDWn(1,0x7777); P2+=LDWn(5,0x6666); P2+=[0xD9]                    # EXX: code 1 -> BC', code 5 -> BC
P2+=nfmap.enc(77,7,11)                                                            # LDW HL',R3 -> HL' = 7788 (upper half kept)
P2+=LDWn(1,0xBEEF); P2+=[0x18,0xFE]
words(P2,'prog_bank.mem')

# EXINI: EXX swaps the group; EXINI returns to the main one (see tb_exini.v)
P7=[]
def ldw7(rr,val): P7.extend(LDW(rr,val))
EXINI=nfmap.enc(291)
ldw7(0,0x1111); P7.append(0xD9); ldw7(0,0x2222); P7.extend(EXINI); ldw7(0,0x3333)      # BC: 1111 | EXX | 2222 (shadow) | EXINI | 3333 (main)
P7.extend(EXINI); ldw7(2,0x4444)                                                          # EXINI with the group already main: no effect
P7.append(0xD9); P7.append(0xD9); P7.append(0x08); P7.extend(EXINI); ldw7(7,0x5555)        # EX AF,AF' active; EXINI returns AF/AF' to AF
P7.extend([0xD9,0x18,0xFE])
words(P7,'prog_exini.mem')

# CPL/NEG: tb_cplneg. main group: BC,DE,HL,AX ; after EXX: BC',DE',HL'
P8=[]
def ldw8(rr,val): P8.extend(LDW(rr,val))
def ldl8(rr,val): P8.extend(LDLn(OLD2NEW[rr],val))
CPLID={0:294,1:169,2:170}; NEGID={0:295,1:172,2:173}
def cpl8(sz,rr): P8.extend(nfmap.enc(CPLID[sz],1,OLD2NEW[rr]))
def neg8(sz,rr): P8.extend(nfmap.enc(NEGID[sz],OLD2NEW[rr],1))
ldw8(0,0x1234); cpl8(0,0)                       # CPLB BC          -> BC = 12CB
ldl8(7,1); neg8(2,7)                            # NEGL AX          -> AX = FFFFFFFF
ldw8(2,0x00FF); neg8(0,2)                       # NEGB DE: A <- 0-FF -> AX = FFFFFF01 (low byte only)
cpl8(1,2)                                       # CPLW DE          -> DE = FF00
ldw8(4,0x0001); neg8(1,4)                       # NEGW HL          -> HL = FFFF
P8.append(0xD9)                                 # EXX
ldl8(0,0x55667788); cpl8(2,0)                   # CPLL BC'         -> AA998877
ldl8(2,0x00000002); neg8(2,2)                   # NEGL DE'         -> FFFFFFFE
ldl8(4,0x89ABCDEF); cpl8(1,4)                   # CPLW HL'         -> 89AB3210 (upper half kept)
P8.extend([0x18,0xFE]); words(P8,'prog_cplneg.mem')
# block program: LDIR, LDDR, CPIR, INIR, OTIR (see tb_blk.v)
P3=[]; pcs={}
def ldrr(rr,val): P3.extend(LDW(rr,val))
def mark(n): pcs[n]=len(P3)
ldrr(4,0x0100); ldrr(2,0x0200); ldrr(0,5); mark('ldir'); P3.extend([0xED,0xB0]); mark('after_ldir')
ldrr(4,0x0124); ldrr(2,0x0224); ldrr(0,3); mark('lddr'); P3.extend([0xED,0xB8]); mark('after_lddr')
P3.extend([0x3E,0x43]); ldrr(4,0x0100); ldrr(0,5); mark('cpir'); P3.extend([0xED,0xB1]); mark('after_cpir')
ldrr(4,0x0300); ldrr(0,0x0378); mark('inir'); P3.extend([0xED,0xB2]); mark('after_inir')
ldrr(4,0x0100); ldrr(0,0x0377); mark('otir'); P3.extend([0xED,0xB3]); mark('after_otir')
mark('end'); P3.extend([0x18,0xFE])
mem=P3+[0]*(4096-len(P3))
mem[0x100:0x105]=[0x41,0x42,0x43,0x44,0x45]; mem[0x122:0x125]=[0x61,0x62,0x63]
wimg(mem,'prog_blk.mem')
open('prog_blk_pcs.vh','w').write(''.join("localparam PC_%s = 16'h%04x;\n"%(n.upper(),a) for n,a in pcs.items()))

# IN/OUT (C),r program (tb_io)
P4=[]
def ldrr4(rr,val): P4.extend(LDW(rr,val))
ldrr4(0,0x0378); ldrr4(2,0xABCD); ldrr4(4,0x1234); P4.extend([0x3E,0x41])
for o in (0x61,0x69,0x51,0x59,0x79): P4.extend([0xED,o])
for o in (0x50,0x78,0x58,0x40,0x70,0x71): P4.extend([0xED,o])
P4.extend([0x18,0xFE]); words(P4,'prog_io.mem')

# IRQ-during-LDIR program: same as the start of prog_blk, handler at 0x40 returns to the LDIR by JR
P5=[]
def ldrr5(rr,val): P5.extend(LDW(rr,val))
ldrr5(4,0x0100); ldrr5(2,0x0200); ldrr5(0,5); P5.extend([0xED,0xB0]); P5.extend([0x18,0xFE])
mem5=P5+[0]*(4096-len(P5)); mem5[0x100:0x105]=[0x41,0x42,0x43,0x44,0x45]
mem5[0x40:0x42]=[0x18,(0x12-0x42)&255]       # handler: JR LDIR (PC 0x12; REV15 LDW = 6 bytes)
wimg(mem5,'prog_irq.mem')

# real interrupt programs (tb_irq2): SP, IM 1 or IM 2, EI, LDIR; handler: LD A,41 / OUT (77),A / EI / RETI
def mk_irq(name,im2):
    P=[0x31,0x00,0x0F]
    if im2: P+= [0x3E,0x02, 0xED,0x47, 0xED,0x5E]
    else:   P+= [0xED,0x56]
    P+=[0xFB]
    for rr,v in ((4,0x0100),(2,0x0200),(0,5)): P+=LDW(rr,v)
    pc=len(P); P+=[0xED,0xB0,0x18,0xFE]
    m=P+[0]*(4096-len(P)); h=[0x3E,0x41,0xD3,0x77,0xFB,0xED,0x4D]
    m[0x38:0x38+len(h)]=h; m[0x50:0x50+len(h)]=h; m[0x100:0x105]=[0x41,0x42,0x43,0x44,0x45]; m[0x2FF]=0x50; m[0x300]=0x00
    wimg(m,name)
    return pc
PC_IM1=mk_irq('prog_irq1.mem',0); PC_IM2=mk_irq('prog_irq2.mem',1)
open('prog_irq_pcs.vh','w').write("localparam PC_IM1 = 16'h%04x;\nlocalparam PC_IM2 = 16'h%04x;\n"%(PC_IM1,PC_IM2))

# tb_irq3: EI delay and LD A,I flags
def wmem(name,P,handler=None):
    m=P+[0]*(4096-len(P))
    if handler: m[0x38:0x38+len(handler)]=handler
    wimg(m,name)
wmem('prog_irq3.mem',[0x31,0x00,0x0F, 0xED,0x56, 0xFB, 0x3E,0x55, 0x18,0xFE],[0xD3,0x77,0xED,0x4D])
wmem('prog_ldai.mem',[0xFB, 0x3E,0x80, 0xED,0x47, 0x3E,0x00, 0xED,0x57, 0xF3, 0x3E,0x00, 0xED,0x57, 0x18,0xFE])

# tb_xing: accesses that cross the 8-byte word (odd SP): PUSH/POP/CALL/RET
P6=[0x31,0x01,0x0F]+LDW(0,0x1234)+[0xC5, 0xD1, 0xCD,0x20,0x00, 0x18,0xFE]
m6=P6+[0]*(4096-len(P6)); m6[0x20]=0xC9
wimg(m6,'prog_xing.mem')
import subprocess, sys as _s; subprocess.run([_s.executable, __import__("os").path.join(__import__("os").path.dirname(__import__("os").path.abspath(__file__)), "gen_mainlen.py")], check=True)   # OPT12
