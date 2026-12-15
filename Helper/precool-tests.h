// No hardware writes from --test, even when the installer runs it as root.
static float fakeMode[2],fakeTarget[2],fakeRPM[2];
static uint32_t failKey;
static bool simulatedFan(uint32_t key,bool byte,bool writing,float *value) {
    if (key==failKey) return false;
    if (key=='FNum') { assert(byte && !writing); *value=2; return true; }
    for (int i=0;i<2;i++) {
        if (key==modes[i]) {
            assert(byte);
            if (writing) fakeMode[i]=*value; else *value=fakeMode[i];
        } else if (key==targets[i]) {
            assert(!byte);
            if (writing) fakeTarget[i]=*value; else *value=fakeTarget[i];
        } else if (key==maxima[i]) {
            assert(!byte && !writing); *value=5000+i*500;
        } else if (key==speeds[i]) {
            assert(!byte && !writing); *value=fakeRPM[i];
        } else continue;
        return true;
    }
    return false;
}
static void testCooling(void) {
    Fans fans;
    assert(fanPair(simulatedFan,&fans));
    assert(boostFans(simulatedFan,fans));
    assert(fakeTarget[0]==5000 && fakeTarget[1]==5500);
    assert(!coolingDuration('0') && !coolingDuration('9'));
    Cooling shortRun={100,32,coolingDuration('1')}, longRun={100,32,coolingDuration('6')};
    assert(shortRun.duration==180 && longRun.duration==360);
    assert(boostHealthy(simulatedFan,shortRun,101) && !boostHealthy(simulatedFan,longRun,120));
    fakeRPM[0]=4900; fakeRPM[1]=5400;
    assert(boostHealthy(simulatedFan,shortRun,279.9) && !boostHealthy(simulatedFan,shortRun,280));
    assert(boostHealthy(simulatedFan,longRun,280) && boostHealthy(simulatedFan,longRun,459.9));
    assert(!boostHealthy(simulatedFan,longRun,460));
    assert(fakeTarget[0]==5000 && fakeTarget[1]==5500);
    SessionFans automatic={0};
    assert(fanAction(&automatic,NSProcessInfoThermalStateCritical,1)==FansIdle);
    assert(fanAction(&automatic,NSProcessInfoThermalStateSerious,1)==FansIdle);
    assert(fanAction(&automatic,NSProcessInfoThermalStateNominal,1)==FansIdle);
    assert(fanAction(&automatic,NSProcessInfoThermalStateFair,2)==FansStart);
    automatic.boost=(Cooling){2,36.1,SessionBoost};
    assert(fanAction(&automatic,NSProcessInfoThermalStateFair,500)==FansCheck);
    assert(boostHealthy(simulatedFan,automatic.boost,500));
    fakeRPM[1]=0;
    assert(!boostHealthy(simulatedFan,automatic.boost,501));
    fakeRPM[1]=5400;
    assert(fanAction(&automatic,NSProcessInfoThermalStateNominal,502)==FansCheck);
    assert(fanAction(&automatic,NSProcessInfoThermalStateFair,510)==FansCheck);
    assert(fanAction(&automatic,NSProcessInfoThermalStateNominal,511)==FansCheck);
    assert(fanAction(&automatic,NSProcessInfoThermalStateNominal,521)==FansRestore);
    automatic=(SessionFans){.fallback=true};
    assert(fanAction(&automatic,NSProcessInfoThermalStateFair,530)==FansIdle);
    assert(fanAction(&automatic,NSProcessInfoThermalStateNominal,540)==FansIdle);
    assert(fanAction(&automatic,NSProcessInfoThermalStateNominal,550)==FansIdle);
    assert(fanAction(&automatic,NSProcessInfoThermalStateFair,551)==FansStart);
    assert(fanPair(simulatedFan,&fans) && !boostFans(simulatedFan,fans));
    failKey=modes[0];
    assert(!automaticFans(simulatedFan) && fakeMode[1]==0);
    failKey=0;
    assert(automaticFans(simulatedFan) && fakeMode[0]==0);
    assert(fanPair(simulatedFan,&fans));
    failKey=targets[1];
    assert(!boostFans(simulatedFan,fans));
    assert(automaticFans(simulatedFan) && !fakeMode[0] && !fakeMode[1]);
    failKey='FNum';
    assert(!fanPair(simulatedFan,&fans));
    failKey=0;
    Limits saved=limits;
    limits=parseLimits(DEFAULT_LIMITS,sizeof(DEFAULT_LIMITS)-1);
    Reading r={80,0,0,true,true,{32,32,32}};
    assert(canCool(r,0,90) && !canCool(r,0,50) && !canCool(r,1,90) && !canCool(r,0,-1));
    r.thermal=1; assert(!canCool(r,0,90)); r.thermal=0;
    r.pct=50; assert(!canCool(r,0,90));
    r.plugged=1; assert(canCool(r,0,90));
    r.owner=false; assert(!canCool(r,0,90)); r.owner=true;
    r.t[1]=NAN; assert(!canCool(r,0,90));
    limits=saved;
    puts("PASS: sustained session cooling, fan targets, 3- and 6-minute timeouts, hinge, thermal pressure, partial failure and recovery");
}
