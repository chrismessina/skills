// Runs as the invoking user; evaluates Touch ID via the public LocalAuthentication
// API, which (unlike SecurityAgent) works while the screen is being captured.
// exit 0 = authenticated, 1 = refused/unavailable, 2 = timed out.
#import <Foundation/Foundation.h>
#import <LocalAuthentication/LocalAuthentication.h>

int main(int argc, const char **argv) {
  @autoreleasepool {
    NSString *reason = (argc > 1) ? @(argv[1]) : @"run a command as root";
    LAContext *ctx = [LAContext new];
    NSError *err = nil;
    if (![ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:&err]) return 1;

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL ok = NO;
    [ctx evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics
        localizedReason:reason
                  reply:^(BOOL success, NSError *e) { ok = success; dispatch_semaphore_signal(sem); }];

    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30ull * NSEC_PER_SEC)) != 0) {
      [ctx invalidate];
      return 2;
    }
    return ok ? 0 : 1;
  }
}
