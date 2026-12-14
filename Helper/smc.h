#import <IOKit/IOKitLib.h>
typedef struct {
    uint32_t key;
    uint8_t version[6], padding[2], limits[16];
    struct { uint32_t size, type; uint8_t flags; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} SMCRequest;
_Static_assert(sizeof(SMCRequest)==80,"SMC ABI");
static io_connect_t smc;
static bool smcOpen(void) {
    io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSMC"));
    if(!s)return false;
    IOReturn r=IOServiceOpen(s,mach_task_self(),0,&smc);
    IOObjectRelease(s);
    return r==0;
}
static double readTemperature(uint32_t key){
    if (!smc) return NAN;
    SMCRequest in={.key=key,.command=9}, out={};
    size_t len=sizeof out;
    if(IOConnectCallStructMethod(smc,2,&in,sizeof in,&out,&len)||out.result||len!=sizeof out)return NAN;
    in.info=out.info;
    in.command=5;
    if (IOConnectCallStructMethod(smc,2,&in,sizeof in,&out,&len)||out.result||len!=sizeof out)return NAN;
    if (in.info.type=='flt ' && in.info.size==4){float f;memcpy(&f,out.bytes,4);return f;}
    if (in.info.type=='sp78' && in.info.size==2)return (int8_t)out.bytes[0]+out.bytes[1]/256.0;
    return NAN;
}
