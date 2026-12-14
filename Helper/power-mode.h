// pmset reports separate preferences for battery and AC power. Never infer the
// saved battery preference from the currently active mode (which may be AC).
typedef struct { NSString *key; int mode; } BatteryProfile;
static BatteryProfile parseBatteryProfile(NSString *text) {
    bool batterySection=false;
    BatteryProfile profile={nil,-1};
    NSCharacterSet *space=NSCharacterSet.whitespaceCharacterSet;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *row=[line stringByTrimmingCharactersInSet:space];
        if ([row hasSuffix:@":"]) {
            batterySection=[row isEqual:@"Battery Power:"];
            continue;
        }
        if (!batterySection) continue;
        NSScanner *scanner=[NSScanner scannerWithString:row];
        NSString *key=nil;
        if (![scanner scanUpToCharactersFromSet:space intoString:&key] ||
            (![key isEqual:@"powermode"] && ![key isEqual:@"lowpowermode"])) continue;
        int value;
        if (profile.key || ![scanner scanInt:&value] || !scanner.isAtEnd ||
            value<0 || value>([key isEqual:@"powermode"] ? 2 : 1)) return (BatteryProfile){nil,-1};
        profile=(BatteryProfile){key,value};
    }
    return profile;
}

typedef bool (*PowerCommand)(NSArray<NSString *> *,NSString **);
static BatteryProfile readProfile(PowerCommand command) {
    NSString *output=nil;
    if (!command(@[@"-g",@"custom"],&output)) return (BatteryProfile){nil,-1};
    BatteryProfile profile=parseBatteryProfile(output);
    if (!profile.key) eventLog(@"Cannot identify battery power mode");
    return profile;
}

// An empty marker (including older versions) owns only the sleep override.
// Save a single validated byte before changing the preference so launchd can
// finish the same restoration after a crash, even if the charger is connected.
static bool enterLowPower(const char *marker, PowerCommand command) {
    BatteryProfile previous=readProfile(command);
    if (!previous.key) return false;
    if (previous.mode==1) return true;
    int fd=open(marker,O_WRONLY|O_CLOEXEC|O_NOFOLLOW);
    if (fd<0) { perror("open power marker"); return false; }
    char mode='0'+previous.mode;
    bool saved=write(fd,&mode,1)==1 && !fsync(fd);
    if (close(fd) || !saved) { perror("save battery mode"); return false; }
    if (!command(@[@"-b",previous.key,@"1"],NULL)) return false;
    eventLog(@"Requested Low Power Mode on battery");
    return true;
}
static bool restoreBatteryMode(const char *marker, PowerCommand command) {
    int fd=open(marker,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
    if (fd<0) { perror("open power marker"); return false; }
    char data[2];
    ssize_t size=read(fd,data,sizeof data);
    if (close(fd) || size<0) { perror("read power marker"); return false; }
    if (!size) return true;
    if (size!=1 || (data[0]!='0' && data[0]!='2')) {
        eventLog(@"Invalid saved power mode");
        return false;
    }
    BatteryProfile current=readProfile(command);
    if (!current.key) return false;
    // Preserve a later manual change and make repeated recovery idempotent.
    if (current.mode!=1) return true;
    int previous=data[0]-'0';
    if (previous==2 && ![current.key isEqual:@"powermode"]) return false;
    if (!command(@[@"-b",current.key,@(previous).stringValue],NULL)) return false;
    if (readProfile(command).mode!=previous) return false;
    eventLog(@"Restored previous battery power mode");
    return true;
}
