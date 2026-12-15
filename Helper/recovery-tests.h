// Included in test() alongside the state-machine fixtures.
{
    Reading good={80,0,0,true,true,{30,30,30}};
    const char *why=NULL;
    for (int fault=0;fault<6;fault++) {
        Reading bad=good;
        if (fault<3) bad.t[fault]=NAN;
        if (fault==3) bad.pct=-1;
        int latch=fault==4 ? -1 : 1;
        int flag=fault==5 ? -1 : 1;
        Recovery gap={0};
        State session=closed;
        assert(monitor(&session,&gap,10,-1,latch,flag,bad,&why)==Wait);
        assert(gap.deadline==12 && why);
        assert(monitor(&session,&gap,11.9,-1,1,1,good,&why)==Wait);
        assert(!why && !gap.deadline && session.since==closed.since);
        assert(monitor(&session,&gap,20,-1,latch,flag,bad,&why)==Wait);
        assert(monitor(&session,&gap,21.9,-1,-1,1,good,&why)==Wait);
        assert(monitor(&session,&gap,22,-1,-1,1,good,&why)==Release);
        assert(!gap.deadline && session.mode==Blocked);
    }
    for (int trigger=0;trigger<7;trigger++) {
        Recovery gap={0};
        State session=closed;
        Reading bad=good;
        bad.t[0]=NAN;
        assert(monitor(&session,&gap,closed.since+7199,-1,1,1,bad,&why)==Wait);
        if (trigger==0) bad.pct=50;
        if (trigger==1) bad.t[2]=35;
        if (trigger==2) bad.thermal=NSProcessInfoThermalStateSerious;
        if (trigger==3) bad.plugged=1;
        if (trigger==4) bad.low=false;
        double when=closed.since+(trigger==5 ? 7200 : 7199.5);
        assert(monitor(&session,&gap,when,-1,trigger==6 ? 0 : 1,1,bad,&why)==Release);
        assert(why && !gap.deadline);
    }
    Recovery gap={0};
    State session={Closing,44,1};
    Reading automatic=good;
    automatic.low=false;
    assert(!cutoff(automatic,0));
    assert(monitor(&session,&gap,1.1,35,0,1,automatic,&why)==Wait);
    assert(monitor(&session,&gap,1.2,-1,1,1,automatic,&why)==Darken);
    for (int tick=1;tick<28800;tick++) {
        int shut=tick%127==0 ? -1 : 1;
        assert(monitor(&session,&gap,1.2+tick*0.25,-1,shut,1,good,&why)==Wait);
    }
    assert(monitor(&session,&gap,7201.2,-1,1,1,good,&why)==Release);
    assert(!strcmp(why,"time limit"));
    limits=parseLimits("1 240 50 35\n",12);
    assert(limits.valid);
    session=closed;
    for (int tick=1;tick<57600;tick++) {
        assert(monitor(&session,&gap,closed.since+tick*0.25,-1,1,1,good,&why)==Wait);
    }
    assert(monitor(&session,&gap,closed.since+14400,-1,1,1,good,&why)==Release);
    assert(!strcmp(why,"time limit"));
    limits=parseLimits("1 120 50 40\n",12);
    assert(limits.valid);
    for (int i=0;i<3;i++) {
        for (int above=0;above<=1;above++) {
            session=closed;
            gap=(Recovery){0};
            Reading warm=good;
            warm.thermal=NSProcessInfoThermalStateFair;
            warm.t[i]=39.9;
            assert(monitor(&session,&gap,10,-1,1,1,warm,&why)==Wait && !why);
            warm.t[i]=40.0+above*0.1;
            warm.t[(i+1)%3]=NAN;
            assert(monitor(&session,&gap,11,-1,1,1,warm,&why)==Release);
            assert(why && !strcmp(why,"battery temperature cutoff"));
        }
    }
    Reading pressure={80,0,NSProcessInfoThermalStateFair,true,true,{36.1,35.8,36.0}};
    session=closed;
    SessionFans assist={0};
    double first=closed.since+1000;
    assert(monitor(&session,&gap,first,-1,1,1,pressure,&why)==Wait && !why);
    assert(fanAction(&assist,pressure.thermal,first)==FansStart);
    assist.boost=(Cooling){first,36.1,SessionBoost};
    assert(monitor(&session,&gap,first+600,-1,1,1,pressure,&why)==Wait && !why);
    assert(fanAction(&assist,pressure.thermal,first+600)==FansCheck);
    assert(session.since==closed.since);
    assert(monitor(&session,&gap,closed.since+7200,-1,1,1,pressure,&why)==Release);
    assert(why && !strcmp(why,"time limit"));
    for (int level=NSProcessInfoThermalStateSerious;level<=NSProcessInfoThermalStateCritical;level++) {
        session=closed;
        Reading elevated=pressure;
        elevated.thermal=level;
        elevated.t[0]=NAN;
        assert(monitor(&session,&gap,first,-1,1,1,elevated,&why)==Release);
        assert(why && !strcmp(why,level==NSProcessInfoThermalStateSerious ?
                              "serious thermal pressure":"critical thermal pressure"));
    }
    session=closed;
    pressure.pct=50;
    assert(monitor(&session,&gap,first,-1,1,1,pressure,&why)==Release);
    assert(!strcmp(why,"battery reserve"));
    puts("PASS: Fair continues past six minutes, original timer, reserve and Serious/Critical release");
    limits=parseLimits(DEFAULT_LIMITS,sizeof(DEFAULT_LIMITS)-1);
    puts("PASS: two- and four-hour replays, read retries, rotating gaps and simultaneous limits");
}
