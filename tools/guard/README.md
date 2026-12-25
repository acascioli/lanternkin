# Guard on the Mac

Every hour `guard.sh` does two things:

- it checks that the server answers. After two failures it shows a notification on the Mac, and another when the server is back. If Apple's network test does not answer either, it blames the network and says nothing;
- once a day it copies the latest backup of phones and shares to the Mac. It keeps a copy only if it is intact and without locations, for 90 days, or longer if no new ones arrive. If no backup has arrived for two days it says so, whatever the reason.

When the Mac is off, asleep or offline it neither checks nor warns, so this is not continuous monitoring.

## Installation

1. Create `guard.local.conf` in this folder (git ignores it):

   ```
   TARGET=<ssh target>
   HOST=<host name>
   DIR=<folder for the copies, full path>
   ```

2. Check that the notification appears and that the backups can be read: `tools/guard/guard.sh tools/guard/guard.local.conf --test`
3. Copy `guard.plist` to `~/Library/LaunchAgents/app.porchlightmap.guard.plist` and replace the three paths.
4. `launchctl bootstrap gui/$UID ~/Library/LaunchAgents/app.porchlightmap.guard.plist`

The first notification may need permission in System Settings > Notifications, under "Script Editor".

To remove it: `launchctl bootout gui/$UID/app.porchlightmap.guard`, then delete the file.

## Tests

```bash
tools/guard/test.sh
```

How to restore a backup is in [`server/README.md`](../../server/README.md#backups).
