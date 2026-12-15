static int jsonStatus(Reading r) {
    int shut=lid(), flag=disabled();
    int a=shut==0 ? angle() : -1;
    const char *reason=cutoff(r,0);
    if ((shut==0 && a<0) || shut<0 || flag<0) reason="lid sensor unavailable";
    if (flag==1 && !marked()) reason="another app disabled sleep";
    if (flag==1 && marked() && !reason) reason=r.low ? "session active" : "preparing Low Power Mode";
    double highest=0;
    for (int i=0;i<3;i++) {
        if (!isfinite(r.t[i]) || r.t[i]<1) { highest=0; break; }
        highest=fmax(highest,r.t[i]);
    }
    NSDictionary *info=@{@"reason":reason ? @(reason) : @"ready",
        @"cooling":coolingStatus(r,shut,a,flag),
        @"battery":@(r.pct),@"heat":@(highest),@"thermal":@(r.thermal),
        @"low":@(r.low),@"automaticLowPower":@YES,@"maxMinutes":@240,@"enabled":@(limits.enabled),@"valid":@(limits.valid),
        @"minutes":@(limits.minutes),@"reserve":@(limits.reserve),
        @"temperature":@(limits.temperature),@"maxTemperature":@(MAX_TEMPERATURE)};
    NSError *error=nil;
    NSData *json=[NSJSONSerialization dataWithJSONObject:info options:0 error:&error];
    if (!json) { eventLog(@"%@",error); return 1; }
    return fwrite(json.bytes,1,json.length,stdout)==json.length ? 0 : 1;
}
