// Fixed-width record in a root-owned directory. Never interpret commands or paths.
#define LIMIT_FILE "/Library/Application Support/local.commute-sleep/limits"
#define MAX_TEMPERATURE 40
#define DEFAULT_LIMITS "1 120 50 35\n"
typedef struct { bool valid, enabled; int minutes, reserve, temperature; } Limits;
static Limits limits;
// The root-owned installation directory fixes the file and its owner.
// Only the user who installed the helper may trigger a session.
static uid_t ownerUID = (uid_t)-1;
static Limits parseLimits(const char *text, ssize_t count) {
    if (count!=12 || text[1]!=' ' || text[5]!=' ' || text[8]!=' ' || text[11]!='\n'
        || (text[0]!='0' && text[0]!='1')) return (Limits){0};
    for(int i=2;i<=10;i++) {
        if (i!=5 && i!=8 && (text[i]<'0'||text[i]>'9')) return (Limits){0};
    }
    int minutes=(text[2]-'0')*100+(text[3]-'0')*10+text[4]-'0';
    int reserve=(text[6]-'0')*10+text[7]-'0';
    int temperature=(text[9]-'0')*10+text[10]-'0';
    if (minutes<5 || minutes>240 || reserve<30 || reserve>90 || temperature<30 || temperature>MAX_TEMPERATURE)
        return (Limits){0};
    return (Limits){true,text[0]=='1',minutes,reserve,temperature};
}
static Limits loadLimits(void) {
    int fd=open(LIMIT_FILE,O_RDONLY|O_NONBLOCK|O_NOFOLLOW_ANY|O_CLOEXEC);
    if (fd<0) return (Limits){0};
    struct stat st;
    char record[13];
    ssize_t n=-1;
    if (!fstat(fd,&st) && S_ISREG(st.st_mode) && st.st_uid>=500 && st.st_nlink==1
        && !(st.st_mode&0077) && st.st_size==12)
    {
        ownerUID=st.st_uid;
        n=read(fd,record,sizeof record);
    }
    close(fd);
    return parseLimits(record,n);
}
