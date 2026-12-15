// Only the two-fan layout with lowercase mode keys is supported. No controller
// unlocks, custom speeds, or writes to temperature limits.
#define COOL_PIPE "/Library/Application Support/local.commute-sleep/precool"
#define COOL_MARKER "/Library/PrivilegedHelperTools/local.commute-sleep.cooling"
enum { ShortBoost=180, LongBoost=360 };
// Keep the original three-minute Start command compatible with older menus.
// The only other accepted request is the six-minute preset.
static int coolingDuration(char command) {
    return command=='1' ? ShortBoost : command=='6' ? LongBoost : 0;
}
static const uint32_t modes[]={'F0md','F1md'}, targets[]={'F0Tg','F1Tg'};
static const uint32_t speeds[]={'F0Ac','F1Ac'}, maxima[]={'F0Mx','F1Mx'};

static bool fanCall(SMCRequest *in, SMCRequest *out) {
    size_t len=sizeof *out;
    return smc && !IOConnectCallStructMethod(smc,2,in,sizeof *in,out,&len) &&
           len==sizeof *out && !out->result;
}
static bool fanTransfer(uint32_t key,bool byte,bool writing,float *value) {
    SMCRequest in={.key=key,.command=9},out={};
    if (!fanCall(&in,&out) || out.info.type!=(byte?'ui8 ':'flt ') ||
        out.info.size!=(byte?1:4)) return false;
    in.info=out.info;
    in.command=writing?6:5;
    if (writing) {
        if (byte) in.bytes[0]=(uint8_t)*value;
        else memcpy(in.bytes,value,sizeof *value);
    }
    if (!fanCall(&in,&out)) return false;
    if (!writing) {
        if (byte) *value=out.bytes[0];
        else memcpy(value,out.bytes,sizeof *value);
    }
    return isfinite(*value);
}
typedef bool (*FanTransfer)(uint32_t,bool,bool,float *);
static float fanRead(FanTransfer bus,uint32_t key,bool byte) {
    float value=0;
    return bus(key,byte,false,&value)?value:NAN;
}
typedef struct { float max[2],rpm[2]; int mode[2]; } Fans;
static bool fanPair(FanTransfer bus,Fans *pair) {
    if (fanRead(bus,'FNum',true)!=2) return false;
    for (int i=0;i<2;i++) {
        float mode=fanRead(bus,modes[i],true);
        float max=fanRead(bus,maxima[i],false), rpm=fanRead(bus,speeds[i],false);
        float target=fanRead(bus,targets[i],false);
        if ((mode!=0 && mode!=1) || !(max>=2000 && max<=10000) ||
            !(rpm>=0 && rpm<=max+500) || !(target>=0 && target<=max+1)) return false;
        pair->mode[i]=(int)mode;
        pair->max[i]=max;
        pair->rpm[i]=rpm;
    }
    return true;
}
static bool boostFans(FanTransfer bus,Fans pair) {
    if (pair.mode[0] || pair.mode[1]) return false;
    for (int i=0;i<2;i++) {
        float manual=1;
        if (!bus(modes[i],true,true,&manual) || !bus(targets[i],false,true,&pair.max[i]) ||
            fanRead(bus,modes[i],true)!=1) return false;
    }
    return true;
}
static bool automaticFans(FanTransfer bus) {
    bool ok=true;
    for (int i=0;i<2;i++) {
        if (fanRead(bus,modes[i],true)==0) continue;
        float automatic=0;
        if (!bus(modes[i],true,true,&automatic) || fanRead(bus,modes[i],true)!=0) ok=false;
    }
    return ok;
}

typedef struct { double since,heat,duration; } Cooling;
static bool canCool(Reading r,int shut,int a) {
    return limits.valid && r.owner && !missing(r) && (r.plugged || r.pct>limits.reserve) &&
           r.thermal==NSProcessInfoThermalStateNominal && shut==0 && a>50;
}
static bool boostHealthy(FanTransfer bus,Cooling boost,double time) {
    double elapsed=time-boost.since;
    if (!(elapsed>=0 && elapsed<boost.duration)) return false;
    Fans pair;
    if (!fanPair(bus,&pair)) return false;
    for (int i=0;i<2;i++) {
        if (pair.mode[i]!=1 || (elapsed>=20 && pair.rpm[i]<pair.max[i]*0.8)) return false;
        if (elapsed>=2 && !(fabsf(fanRead(bus,targets[i],false)-pair.max[i])<=1)) return false;
    }
    return true;
}
static bool coolingMarked(void) {
    struct stat st;
    if (!lstat(COOL_MARKER,&st)) return true;
    if (errno!=ENOENT) { perror("cooling marker"); exit(1); }
    return false;
}
// The helper owns the marker before the first write. On failure launchd retries
// both fans, even when only the first fan switched to manual mode.
static void finishCooling(void) {
    alarm(10);
    if ((!smc && !smcOpen()) || !automaticFans(fanTransfer)) {
        eventLog(@"Fan restoration pending");
        exit(1);
    }
    if (unlink(COOL_MARKER)) { perror("remove cooling marker"); exit(1); }
    alarm(0);
    eventLog(@"Pre-cool ended, both fans automatic");
}
static bool beginCooling(Reading r,int duration,Cooling *boost) {
    Fans pair;
    if (!fanPair(fanTransfer,&pair) || pair.mode[0] || pair.mode[1]) return false;
    alarm(10);
    int fd=open(COOL_MARKER,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0644);
    if (fd<0) { perror("create cooling marker"); exit(1); }
    Cooling record={now(),fmax(r.t[0],fmax(r.t[1],r.t[2])),duration};
    if (write(fd,&record,sizeof record)!=sizeof record || fsync(fd) || close(fd)) {
        perror("save cooling marker"); exit(1);
    }
    if (stopping || lid()!=0 || angle()<=50 || !boostFans(fanTransfer,pair)) {
        eventLog(@"Pre-cool could not start");
        finishCooling();
        return false;
    }
    *boost=record;
    eventLog(@"Pre-cool started for up to %d seconds",duration);
    return true;
}
static int coolingPipe(void) {
    int fd=open(COOL_PIPE,O_RDONLY|O_NONBLOCK|O_NOFOLLOW_ANY|O_CLOEXEC);
    if (fd<0) return -1;
    struct stat st;
    if (fstat(fd,&st) || !S_ISFIFO(st.st_mode) || st.st_uid!=ownerUID ||
        st.st_nlink!=1 || st.st_mode&0077) { close(fd); return -1; }
    return fd;
}
static void serviceCooling(int fd,Cooling *boost,Reading r,int shut,int a,bool session) {
    char bytes[512];
    ssize_t n=read(fd,bytes,sizeof bytes);
    int duration=n==1 ? coolingDuration(bytes[0]) : 0;
    if (boost->duration) {
        // Another Start must never reset or extend the original deadline.
        if (session || (n>0 && !duration) || (n<0 && errno!=EAGAIN) ||
            !canCool(r,shut,a) || !boostHealthy(fanTransfer,*boost,now())) {
            finishCooling();
            *boost=(Cooling){0};
        }
    } else if (!session && duration && canCool(r,shut,a) && disabled()==0) {
        beginCooling(r,duration,boost);
    }
}
static NSDictionary *coolingStatus(Reading r,int shut,int a,int flag) {
    Fans pair;
    if (!fanPair(fanTransfer,&pair)) return @{};
    if (coolingMarked()) {
        Cooling record;
        int fd=open(COOL_MARKER,O_RDONLY|O_NOFOLLOW|O_CLOEXEC);
        if (fd<0) return @{@"state":@"busy"};
        ssize_t count=read(fd,&record,sizeof record);
        close(fd);
        if (count!=sizeof record || !isfinite(record.heat) || !isfinite(record.since) ||
            (record.duration!=ShortBoost && record.duration!=LongBoost))
            return @{@"state":@"busy"};
        return @{@"state":@"active",@"startHeat":@(record.heat),
                 @"seconds":@(fmax(0,ceil(record.duration-(now()-record.since)))),
                 @"rpm":@(round(fmin(pair.rpm[0],pair.rpm[1])))};
    }
    if (pair.mode[0] || pair.mode[1]) return @{@"state":@"busy"};
    return @{@"maxSeconds":@(LongBoost),@"state":canCool(r,shut,a) && flag==0 ? @"ready":@"blocked"};
}
