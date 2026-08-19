#import "AHMeshManager.h"
#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <ifaddrs.h>
#import <net/if.h>

#define AH_MESH_PORT 58240

static NSArray<NSString *> *AHGetBroadcastAddresses(void) {
    NSMutableArray *addrs = [NSMutableArray arrayWithObject:@"255.255.255.255"];
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) == 0) {
        struct ifaddrs *temp = interfaces;
        while (temp != NULL) {
            if (temp->ifa_addr && temp->ifa_addr->sa_family == AF_INET) {
                if ((temp->ifa_flags & IFF_BROADCAST) && (temp->ifa_flags & IFF_UP) && !(temp->ifa_flags & IFF_LOOPBACK)) {
                    struct sockaddr_in *dst = (struct sockaddr_in *)temp->ifa_dstaddr;
                    if (dst) {
                        char ip[INET_ADDRSTRLEN];
                        inet_ntop(AF_INET, &(dst->sin_addr), ip, INET_ADDRSTRLEN);
                        NSString *str = [NSString stringWithUTF8String:ip];
                        if (str.length > 0 && ![addrs containsObject:str]) {
                            [addrs addObject:str];
                        }
                    }
                }
            }
            temp = temp->ifa_next;
        }
        freeifaddrs(interfaces);
    }
    return addrs;
}

@implementation AHMeshManager {
    int _listenSocket;
    BOOL _isListening;
    dispatch_queue_t _meshQueue;
}

+ (instancetype)sharedInstance {
    static AHMeshManager *sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [[self alloc] init];
    });
    return sharedInstance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _listenSocket = -1;
        _isListening = NO;
        _meshQueue = dispatch_queue_create("com.audiohandoff.mesh.ios", DISPATCH_QUEUE_SERIAL);
        _deviceId = [[NSUUID UUID] UUIDString];
        _deviceName = [[UIDevice currentDevice] name] ?: @"iPhone";
    }
    return self;
}

- (void)startListening {
    dispatch_async(_meshQueue, ^{
        [self setupSocket];
    });
}

- (void)stopListening {
    _isListening = NO;
    if (_listenSocket >= 0) {
        close(_listenSocket);
        _listenSocket = -1;
    }
}

- (void)setupSocket {
    _listenSocket = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (_listenSocket < 0) {
        NSLog(@"[AudioHandoff:Mesh] Failed to create socket: %d", errno);
        return;
    }

    int reuse = 1;
    setsockopt(_listenSocket, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    setsockopt(_listenSocket, SOL_SOCKET, SO_REUSEPORT, &reuse, sizeof(reuse));

    int broadcast = 1;
    setsockopt(_listenSocket, SOL_SOCKET, SO_BROADCAST, &broadcast, sizeof(broadcast));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_len = sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons(AH_MESH_PORT);
    addr.sin_addr.s_addr = htonl(INADDR_ANY);

    if (bind(_listenSocket, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        NSLog(@"[AudioHandoff:Mesh] Failed to bind socket on port %d: %d", AH_MESH_PORT, errno);
        close(_listenSocket);
        _listenSocket = -1;
        return;
    }

    _isListening = YES;
    NSLog(@"[AudioHandoff:Mesh] iOS listening for AudioHandoff packets on UDP :%d", AH_MESH_PORT);

    [self receiveLoop];
}

- (void)receiveLoop {
    uint8_t buffer[65535];
    struct sockaddr_in clientAddr;
    socklen_t addrLen = sizeof(clientAddr);

    while (_isListening) {
        ssize_t bytesRead = recvfrom(_listenSocket, buffer, sizeof(buffer), 0, (struct sockaddr *)&clientAddr, &addrLen);
        if (bytesRead <= 0) continue;

        NSData *data = [NSData dataWithBytes:buffer length:bytesRead];
        NSString *ipStr = [NSString stringWithUTF8String:inet_ntoa(clientAddr.sin_addr)];

        NSError *err = nil;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
        if (json && [json isKindOfClass:[NSDictionary class]]) {
            NSString *senderId = json[@"sender"][@"id"];
            if ([senderId isEqualToString:_deviceId]) {
                continue; // Ignore our own loopback
            }

            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate didReceiveMeshMessage:json fromIP:ipStr];
            });
        }
    }
}

- (void)broadcastType:(NSString *)type
       targetHeadphone:(NSString *)headphone
         targetAddress:(NSString *)address
               payload:(NSDictionary *)payload {
    
    NSMutableDictionary *msg = [NSMutableDictionary dictionary];
    msg[@"v"] = @(1);
    msg[@"type"] = type ?: @"ANNOUNCE";
    msg[@"msg_id"] = [[NSUUID UUID] UUIDString];
    msg[@"timestamp"] = @([[NSDate date] timeIntervalSince1970]);
    msg[@"sender"] = @{
        @"id": _deviceId,
        @"name": _deviceName,
        @"platform": @"ios"
    };
    
    NSMutableDictionary *targetBt = [NSMutableDictionary dictionary];
    if (headphone) targetBt[@"name"] = headphone;
    if (address) targetBt[@"address"] = address;
    msg[@"target_bt"] = targetBt;
    
    if (payload) {
        msg[@"payload"] = payload;
    }

    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:msg options:0 error:&err];
    if (!data) return;

    NSArray<NSString *> *bcastAddrs = AHGetBroadcastAddresses();

    dispatch_async(_meshQueue, ^{
        if (self->_listenSocket < 0) return;

        for (NSString *bcastIP in bcastAddrs) {
            struct sockaddr_in destAddr;
            memset(&destAddr, 0, sizeof(destAddr));
            destAddr.sin_len = sizeof(destAddr);
            destAddr.sin_family = AF_INET;
            destAddr.sin_port = htons(AH_MESH_PORT);
            destAddr.sin_addr.s_addr = inet_addr([bcastIP UTF8String]);

            sendto(self->_listenSocket, data.bytes, data.length, 0, (struct sockaddr *)&destAddr, sizeof(destAddr));
            NSLog(@"[AudioHandoff:Mesh] iOS broadcasted %@ -> %@:%d", type, bcastIP, AH_MESH_PORT);
        }
    });
}

@end
