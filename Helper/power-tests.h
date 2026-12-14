// Exercise the real marker and argument handling without touching pmset.
static int mockMode, mockWrites;
static bool rejectWrite;
static NSString *mockKey;
static bool mockPM(NSArray<NSString *> *args,NSString **output) {
    if (output) {
        assert(([args isEqual:@[@"-g",@"custom"]]));
        *output=[NSString stringWithFormat:@"Battery Power:\n %@    %d\nAC Power:\n powermode 2\n",mockKey,mockMode];
        return true;
    }
    assert(args.count==3 && [args[0] isEqual:@"-b"] && [args[1] isEqual:mockKey]);
    mockWrites++;
    if (rejectWrite) return false;
    mockMode=args[2].intValue;
    return true;
}
static void testBatteryProfile(void) {
    assert(parseBatteryProfile(@"AC Power:\n powermode 1").mode==-1);
    assert(parseBatteryProfile(@"Battery Power:\n powermode 3").mode==-1);
    assert(parseBatteryProfile(@"Battery Power:\n lowpowermode 0x").mode==-1);
    assert(parseBatteryProfile(@"Battery Power:\n powermode 2\n powermode 1").mode==-1);
    assert(parseBatteryProfile(@"AC Power:\n powermode 2\nBattery Power:\n powermode 0").mode==0);
    for (int scenario=0;scenario<7;scenario++) {
        char path[]="/tmp/commute-test.XXXXXXXX";
        int fd=mkstemp(path);
        assert(fd>=0);
        assert(!close(fd));
        mockKey=scenario==3 ? @"lowpowermode" : @"powermode";
        int original=scenario<=2 ? scenario : 0;
        mockMode=original;
        mockWrites=0;
        rejectWrite=scenario==4;
        assert(enterLowPower(path,mockPM)==!rejectWrite);
        assert(mockWrites==(original!=1));
        if (!rejectWrite) assert(mockMode==1);
        if (scenario==5) mockMode=2; // Manual change after activation.
        if (scenario==6) {
            rejectWrite=true;
            assert(!restoreBatteryMode(path,mockPM));
            rejectWrite=false;
        }
        assert(restoreBatteryMode(path,mockPM));
        assert(mockMode==(scenario==5 ? 2 : original));
        int writes=mockWrites;
        assert(restoreBatteryMode(path,mockPM) && writes==mockWrites);
        assert(!unlink(path));
    }
    rejectWrite=false;
    puts("PASS: battery-only activation, restoration, manual changes and crash recovery");
}
