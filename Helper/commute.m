#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDManager.h>
#import <sys/stat.h>
#import <signal.h>
#import <time.h>
#import "smc.h"

// The marker lives in a root-owned directory and survives a restart, as pmset can.
#define MARKER "/Library/PrivilegedHelperTools/local.commute-sleep.active"
#include "limits.h"
static void eventLog(NSString *format,...) NS_FORMAT_FUNCTION(1,2);
static void eventLog(NSString *format,...) {
    va_list args;
    va_start(args,format);
    NSString *message=[[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr,"%s %s\n",NSDate.date.description.UTF8String,message.UTF8String);
}
static volatile sig_atomic_t stopping;
static void stop(int sig) { (void)sig; stopping=1; }
static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)/1e9; }
static io_service_t power, battery;
static IOHIDDeviceRef hinge;
static int number(io_service_t s, CFStringRef key) {
    if (!s) return -1;
    id v=CFBridgingRelease(IORegistryEntryCreateCFProperty(s,key,NULL,0));
    return [v isKindOfClass:NSNumber.class] ? [v intValue] : -1;
}
static int lid(void) { return number(power,CFSTR("AppleClamshellState")); }
static int disabled(void) { return number(power,CFSTR("SleepDisabled")); }
static int angle(void) {
    uint8_t buf[8]={1}; CFIndex size=sizeof buf;
    if (!hinge || IOHIDDeviceGetReport(hinge,kIOHIDReportTypeInput,1,buf,&size)
        || size!=3 || buf[0]!=1) return -1;
    int a=buf[1]+256*buf[2];
    return a<=180 ? a : -1;
}
static bool setup(void) {
    battery=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"));
    NSMutableDictionary *match=CFBridgingRelease(IOServiceMatching("IOHIDDevice"));
    match[@"PrimaryUsagePage"]=@32; match[@"PrimaryUsage"]=@138; match[@"Product"]=@"las";
    io_service_t svc=IOServiceGetMatchingService(kIOMainPortDefault,(__bridge_retained CFDictionaryRef)match);
    if (!svc) return false;
    hinge=IOHIDDeviceCreate(NULL,svc);
    IOObjectRelease(svc);
    return hinge && !IOHIDDeviceOpen(hinge,0) && battery && power && (smc || smcOpen());
}

typedef struct {
    int pct, plugged, thermal;
    bool low, owner;
    double t[3];
} Reading;
static Reading sample(void) {
    struct stat st;
    NSProcessInfo *p=NSProcessInfo.processInfo;
    return (Reading){
        number(battery,CFSTR("CurrentCapacity")), number(battery,CFSTR("ExternalConnected")),
        (int)p.thermalState,p.lowPowerModeEnabled,
        !stat("/dev/console",&st) && st.st_uid==ownerUID,
        {readTemperature('TB0T'),readTemperature('TB1T'),readTemperature('TB2T')}};
}
// Confirmed limits always take priority, even if another sensor failed.
static const char *confirmed(Reading r, double elapsed) {
    if (!limits.valid) return "settings unavailable";
    if (!limits.enabled) return "paused";
    if (elapsed>=limits.minutes*60) return "time limit";
    if (r.pct>=0 && r.pct<=limits.reserve) return "battery reserve";
    for (int i=0;i<3;i++)
        if (r.t[i]>=limits.temperature) return "battery temperature cutoff";
    switch (r.thermal) {
        case NSProcessInfoThermalStateNominal:
        case NSProcessInfoThermalStateFair: break;
        case NSProcessInfoThermalStateSerious: return "serious thermal pressure";
        case NSProcessInfoThermalStateCritical: return "critical thermal pressure";
        default: return "unknown thermal state";
    }
    if (r.plugged>0) return "external power";
    if (!r.owner) return "console user changed";
    return NULL;
}
static const char *missingTemperature(Reading r) {
    static const char *keys[]={"TB0T unavailable","TB1T unavailable","TB2T unavailable"};
    for (int i=0;i<3;i++)
        if (!isfinite(r.t[i]) || r.t[i]<1) return keys[i];
    return NULL;
}
static const char *missing(Reading r) {
    if (r.pct<0 || r.pct>100 || r.plugged<0) return "battery status unavailable";
    return missingTemperature(r);
}
static const char *cutoff(Reading r,double elapsed) {
    return confirmed(r,elapsed) ?: missing(r);
}
static void report(Reading r,const char *event) {
    int shut=lid();
    NSString *hingeReading=shut==0 ? [@(angle()) stringValue] : @"n/a";
    eventLog(@"%s | charge %d%% AC %d low-power %d thermal %d pack %.2f/%.2f/%.2f C lid %d angle %@ disabled %d",
        event,r.pct,r.plugged,r.low,r.thermal,r.t[0],r.t[1],r.t[2],shut,hingeReading,disabled());
}
static bool runPM(NSArray<NSString *> *args, NSString **output) {
    NSTask *task=[NSTask new];
    task.executableURL=[NSURL fileURLWithPath:@"/usr/bin/pmset"];
    task.arguments=args;
    NSPipe *pipe=output ? [NSPipe pipe] : nil;
    if (output) task.standardOutput=pipe;
    NSError *err=nil;
    if (![task launchAndReturnError:&err]) { eventLog(@"pmset launch failed %@",err); return false; }
    if (output) {
        NSData *bytes=[pipe.fileHandleForReading readDataToEndOfFile];
        *output=[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
    }
    [task waitUntilExit];
    if (task.terminationStatus) eventLog(@"pmset %@ returned %d",args,task.terminationStatus);
    return task.terminationStatus==0;
}
static bool pm(NSArray<NSString *> *args) { return runPM(args,NULL); }
#include "power-mode.h"
static bool overrideSleep(bool enable) {
    if (!pm(@[@"-a",@"disablesleep",enable?@"1":@"0"])) return false;
    for (int i=0;i<25;i++) {
        if (disabled()==enable) return true;
        usleep(20000);
    }
    eventLog(@"Could not confirm sleep setting %d",enable);
    return false;
}
static bool marked(void) {
    struct stat st;
    if (!lstat(MARKER,&st)) return true;
    if (errno!=ENOENT) { perror("marker"); exit(1); }
    return false;
}
#include "precool.h"
#include "status.h"
static void restore(void) {
    // launchd restarts on failure. Leave the recovery marker until verified.
    alarm(10);
    // A failed fan reset must never block the sleep request or power recovery.
    bool released=overrideSleep(false);
    bool fansOK=!coolingMarked() || restoreFans();
    bool restored=restoreBatteryMode(MARKER,runPM);
    if (lid()!=0) {
        eventLog(@"Requesting sleep with lid closed");
        if (!pm(@[@"sleepnow"])) exit(1);
    }
    if (!released || !restored) { eventLog(@"Power recovery pending"); exit(1); }
    if (unlink(MARKER)) { perror("unlink marker"); exit(1); }
    alarm(0);
    eventLog(@"Restored normal sleep");
    if (!fansOK) exit(1);
}
static bool arm(void) {
    if (disabled()!=0 || lid()!=0) return false;
    int fd=open(MARKER,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if (fd<0) { perror("create marker"); return false; }
    alarm(10);
    if (fsync(fd) || close(fd)) { perror("sync marker"); exit(1); }
    if (!overrideSleep(true)) { restore(); return false; }
    return true;
}
typedef enum { Ready, Closing, Closed, Blocked } Mode;
typedef enum { Wait, Arm, Darken, Release } Action;
typedef struct { Mode mode; int peak; double since; } State;
static Action step(State *s, double time, int a, int shut, bool eligible) {
    if (s->mode==Blocked) {
        if (shut==0 && a>=20) *s=(State){Ready,a,0};
        return Wait;
    }
    if (s->mode==Ready) {
        if (shut!=0 || a<0) { s->mode=Blocked; return Wait; }
        if (a>s->peak) s->peak=a;
        if (a<=45 && s->peak-a>=3) {
            s->peak=a;
            if (eligible) { *s=(State){Closing,a,time}; return Arm; }
        }
        return Wait;
    }
    // The hinge predicts closure. Once the OS confirms it, use the OS lid
    // switch until reopening. The retry policy runs before this transition.
    if (s->mode==Closed) {
        if (eligible && shut==1 && time-s->since<limits.minutes*60) return Wait;
        s->mode=Blocked;
        return Release;
    }
    if (eligible && (shut==1 || (shut==0 && a>=0))) {
        if (s->mode==Closing && time-s->since<5 && shut==1) { *s=(State){Closed,0,time}; return Darken; }
        if (s->mode==Closing && time-s->since<5 && a<=48) return Wait;
    }
    s->mode=Blocked;
    return Release;
}

// A single deadline covers the entire gap, even if the failing input changes.
// We never fabricate readings and never start a session with an incomplete sample.
typedef struct { double deadline; } Recovery;
static Action monitor(State *state, Recovery *gap, double time, int a, int shut,
                      int flag, Reading r, const char **reason) {
    double elapsed=state->mode==Closed ? time-state->since : 0;
    *reason=confirmed(r,elapsed);
    if (!*reason && state->mode==Closed && !r.low) *reason="Low Power Mode off";
    if (!*reason && flag==0) *reason="sleep setting changed";
    if (!*reason && (shut==0 && state->mode==Closed)) *reason="Lid open";
    if (!*reason && state->mode==Closing && time-state->since>=5) *reason="Closing timeout";
    if (!*reason) {
        const char *failure=missing(r);
        if (shut<0) failure="lid switch unavailable";
        else if (flag<0) failure="sleep setting unavailable";
        else if (state->mode==Closing && shut==0 && a<0) failure="hinge angle unavailable";
        if (failure) {
            if (!gap->deadline) gap->deadline=time+2.0;
            *reason=failure;
            if (time<gap->deadline) return Wait;
        }
    }
    gap->deadline=0;
    return step(state,time,a,shut,!*reason);
}

// The hinge may reverse before closing. Wait for the lid switch before
// changing the battery preference, then verify the effective mode with macOS.
static bool beginClosedSession(Reading *r) {
    limits=loadLimits();
    *r=sample();
    if (stopping || lid()!=1 || disabled()!=1 || cutoff(*r,0)) return false;
    if (!r->low && !enterLowPower(MARKER,runPM)) return false;
    double deadline=now()+2;
    while (!stopping) {
        limits=loadLimits();
        *r=sample();
        if (lid()!=1 || disabled()!=1 || cutoff(*r,0)) return false;
        if (r->low) return true;
        if (now()>=deadline) break;
        usleep(50000);
    }
    return false;
}
static int run(void) {
    signal(SIGTERM,stop); signal(SIGINT,stop); signal(SIGALRM,SIG_DFL);
    if (marked()) { eventLog(@"Recovering interrupted session"); restore(); }
    else if (coolingMarked()) finishCooling();
    if (!setup()) { eventLog(@"Sensor setup failed"); return 1; }
    limits=loadLimits();
    int requests=coolingPipe();
    Cooling cooling={0};
    SessionFans sessionFans={0};
    double nextCooling=0;
    State state={Blocked,0,0};
    Recovery gap={0};
    Reading r=sample();
    report(r,cutoff(r,0) ?: "Ready");
    double nextSample=0, nextLog=0, nextLid=0;
    int shut=lid();
    while (!stopping) @autoreleasepool {
        double time=now();
        bool active=state.mode==Closing || state.mode==Closed;
        if (active || cooling.duration) alarm(10);
        if (time>=nextSample || gap.deadline) {
            if (missingTemperature(r)) {
                // A power transition can invalidate the controller connection.
                if (smc) IOServiceClose(smc);
                smc=IO_OBJECT_NULL;
                if (!smcOpen()) smc=IO_OBJECT_NULL;
            }
            Limits updated=loadLimits();
            if (updated.valid!=limits.valid || updated.enabled!=limits.enabled ||
                updated.minutes!=limits.minutes || updated.reserve!=limits.reserve ||
                updated.temperature!=limits.temperature) {
                eventLog(@"Settings valid=%d enabled=%d minutes=%d reserve=%d temperature=%d",
                    updated.valid,updated.enabled,updated.minutes,updated.reserve,updated.temperature);
            }
            limits=updated;
            r=sample(); nextSample=time+1;
        }
        const char *reason=cutoff(r,state.mode==Closed ? time-state.since : 0);
        if (active || time>=nextLid) { shut=lid(); nextLid=time+1; }
        int a=state.mode==Closed || shut==1 ? -1 : angle();
        // Hand the fans back before the hinge can arm the sleep override.
        if (requests>=0 && (time>=nextCooling || (cooling.duration && a<=50))) {
            serviceCooling(requests,&cooling,r,shut,a,active);
            nextCooling=time+0.25;
        }
        if (state.mode==Ready && a<=45 && state.peak-a>=3) {
            shut=lid(); limits=loadLimits(); r=sample(); reason=cutoff(r,0);
        }
        if (state.mode==Ready && shut==1) report(r,reason ?: "No override before closure");
        Action action;
        if (active) {
            bool wasRetrying=gap.deadline!=0;
            int flag=disabled();
            time=now();
            action=monitor(&state,&gap,time,a,shut,flag,r,&reason);
            if (!wasRetrying && gap.deadline) eventLog(@"Retrying sensor reads: %s",reason);
            if (wasRetrying && !gap.deadline && action!=Release)
                eventLog(@"Readings recovered; original session deadline retained");
        } else {
            action=step(&state,time,a,shut,!reason);
        }
        // The normal session checks run first, including battery, time and power.
        if (state.mode==Closed && action==Wait && !gap.deadline &&
            !serviceSessionFans(&sessionFans,r,time)) {
            reason="fan restoration failed";
            action=step(&state,time,a,shut,false);
        }
        if (action==Arm) {
            if (stopping) break;
            if (!arm()) state.mode=Blocked;
            else { eventLog(@"Lid closing, temporary override enabled"); nextSample=0; }
        } else if (action==Darken) {
            if (!pm(@[@"displaysleepnow"]) || !beginClosedSession(&r)) {
                report(r,cutoff(r,0) ?: "Closed session startup failed");
                state.mode=Blocked;
                restore();
            } else {
                report(r,"Closed session started");
                nextLog=time+60;
                nextSample=0;
            }
        } else if (action==Release) {
            report(r,reason ?: (shut==0 ? "Lid open" : "Closing timeout"));
            restore();
            sessionFans=(SessionFans){0};
        } else if (state.mode==Closed && !gap.deadline && time>=nextLog) {
            report(r,"Closed session running"); nextLog=time+60;
        }
        // Poll the hinge only at high frequency when a closure can start.
        usleep(gap.deadline ? 100000 : state.mode==Closed ? 250000 :
               state.mode==Closing ? 25000 : reason ? 500000 : 40000);
    }
    if (marked()) restore();
    else if (cooling.duration) finishCooling();
    return 0;
}

#include "power-tests.h"
#include "precool-tests.h"
static int test(void) {
    testBatteryProfile();
    testCooling();
    Reading r={80,0,0,true,true,{30,30,30}};
    assert(cutoff(r,0));
    assert(!parseLimits("1 241 50 35\n",12).valid);
    assert(!parseLimits("1 120 29 35\n",12).valid);
    assert(!parseLimits("1 120 91 35\n",12).valid);
    for (int reserve=30;reserve<=90;reserve+=5) {
        char record[13];
        int len=snprintf(record,sizeof record,"1 120 %02d 35\n",reserve);
        limits=parseLimits(record,len);
        assert(limits.valid && limits.reserve==reserve);
        r.pct=reserve+1; assert(!cutoff(r,0));
        r.pct=reserve; assert(cutoff(r,0));
    }
    r.pct=80;
    assert(!parseLimits("1 120 50 29\n",12).valid);
    assert(!parseLimits("1 120 50 41\n",12).valid);
    for (int temperature=30;temperature<=40;temperature++) {
        char record[13];
        int len=snprintf(record,sizeof record,"1 120 50 %02d\n",temperature);
        limits=parseLimits(record,len);
        assert(limits.valid && limits.temperature==temperature);
    }
    assert(!parseLimits("1 120 50 35",11).valid);
    assert(!parseLimits("1 0+0 50 35\n",12).valid);
    limits=parseLimits("0 120 50 35\n",12);
    assert(limits.valid && cutoff(r,0));
    limits=parseLimits("1 015 65 33\n",12);
    assert(!cutoff(r,899)); assert(cutoff(r,900));
    r.pct=65; assert(cutoff(r,0)); r.pct=80;
    r.t[2]=33; assert(cutoff(r,0)); r.t[2]=30;
    limits=parseLimits(DEFAULT_LIMITS,sizeof(DEFAULT_LIMITS)-1);
    assert(!cutoff(r,7199)); assert(cutoff(r,7200));
    r.pct=50; assert(cutoff(r,0)); r.pct=51; assert(!cutoff(r,0));
    for(int i=0;i<3;i++){r.t[i]=35;assert(cutoff(r,0));r.t[i]=NAN;assert(cutoff(r,0));r.t[i]=30;}
    r.thermal=NSProcessInfoThermalStateFair;
    assert(!cutoff(r,0));
    for(int i=2;i<=4;i++){r.thermal=i;assert(cutoff(r,0));} r.thermal=0;
    r.low=false;assert(!cutoff(r,0)); r.low=true;
    r.plugged=1;assert(cutoff(r,0)); r.plugged=0;
    r.owner=false;assert(cutoff(r,0));
    State s={Blocked,0,0};
    assert(step(&s,0,0,1,true)==Wait);
    assert(step(&s,1,98,0,true)==Wait);
    assert(step(&s,2,42,0,true)==Arm);
    assert(step(&s,2.2,0,1,true)==Darken);
    State closed=s;
    assert(step(&s,7202,0,1,true)==Wait);
    assert(step(&s,7203,0,1,true)==Release);
    assert(step(&s,7204,0,1,true)==Wait);
    s=closed;assert(step(&s,5,0,1,false)==Release);
    s=closed;assert(step(&s,5,5,0,true)==Release);
    s=closed;assert(step(&s,5,-1,1,true)==Wait);
    assert(step(&s,6,-1,0,true)==Release);
    s=closed;assert(step(&s,5,-1,1,false)==Release);
    s=closed;assert(step(&s,7203,-1,1,true)==Release);
    s=closed;assert(step(&s,5,-1,-1,true)==Release);
    s=(State){Closing,40,0};assert(step(&s,1,-1,0,true)==Release);
    for (int trigger=0;trigger<5;trigger++) {
        s=closed;
        Reading sample={80,0,0,true,true,{30,30,30}};
        double elapsed=trigger==0 ? 7200 : 120;
        if (trigger==1) sample.pct=50;
        if (trigger==2) sample.t[0]=35;
        if (trigger==3) sample.thermal=NSProcessInfoThermalStateSerious;
        if (trigger==4) sample.t[1]=NAN;
        assert(step(&s,s.since+elapsed,-1,1,!cutoff(sample,elapsed))==Release);
        assert(step(&s,8000,-1,1,true)==Wait);
    }
    s=closed;assert(step(&s,5,0,-1,true)==Release);
    s=(State){Closing,40,0};assert(step(&s,5,30,0,true)==Release);
    s=(State){Ready,99,0};assert(step(&s,0,30,0,false)==Wait);
    #include "recovery-tests.h"
    puts("PASS: limits, sensor errors, lid transitions, abort, reopen, closed lockout");
    return 0;
}
int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc==2 && !strcmp(argv[1],"--test")) return test();
        power=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOPMrootDomain"));
        if (argc==2 && !strcmp(argv[1],"--daemon") && geteuid()==0) return run();
        if (argc==2 && !strcmp(argv[1],"--recover") && geteuid()==0) {
            if (marked()) restore();
            else if (coolingMarked()) finishCooling();
            return 0;
        }
        if (argc==2 && !strcmp(argv[1],"--probe")) {
            if (!setup() || lid()!=0 || angle()<20 || disabled()!=0) {
                eventLog(@"Open the lid and check that normal sleep and lid sensing are available.");
                return 1;
            }
            Reading r=sample();
            if (r.pct<0 || r.pct>100 || r.plugged<0) return 1;
            for (int i=0;i<3;i++) {
                if (!isfinite(r.t[i]) || r.t[i]<1 || r.t[i]>100) {
                    eventLog(@"Required battery sensor is unavailable.");
                    return 1;
                }
            }
            puts("Compatible lid and battery readings");
            return 0;
        }
        bool asJSON=argc==2 && !strcmp(argv[1],"--json");
        if (argc!=1 && !asJSON) return 64;
        limits=loadLimits();
        if (!setup()) { eventLog(@"Sensor setup failed"); return 1; }
        Reading r=sample();
        if (asJSON) return jsonStatus(r);
        report(r,cutoff(r,0) ?: "Ready");
        return (angle()<0 || lid()<0 || disabled()<0 || !isfinite(r.t[0]+r.t[1]+r.t[2]));
    }
}
