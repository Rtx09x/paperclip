# PingDrop Android control-action index

Literal action producers and the main listener’s literal dispatch cases recovered from the Android release. Dynamic producers, helper dispatchers, and variables with different decompiler names can add actions. A field listed here is read in that branch. This index gives source locations rather than a wire compatibility contract.

| Action | Android producer source | Main Android receiver | Receiver fields read |
|---|---|---|---|
| `audit_icons` | [j4.java:115](../../.reference/android-decompiled/sources/t6/j4.java#L115) | — | — |
| `battery_update` | [PingDropListener.java:448](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L448) | [Listener:6032](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6032) | charging, level |
| `ble_off` | [z4.java:132](../../.reference/android-decompiled/sources/t6/z4.java#L132) | — | — |
| `calendar_reminder` | — | [Listener:6359](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6359) | calendar, end, key, location, start, title |
| `call_result` | [c0.java:384](../../.reference/android-decompiled/sources/w6/c0.java#L384) | — | — |
| `call_state` | [c.java:163](../../.reference/android-decompiled/sources/w6/c.java#L163) · [c.java:364](../../.reference/android-decompiled/sources/w6/c.java#L364) · [c0.java:399](../../.reference/android-decompiled/sources/w6/c0.java#L399) | — | — |
| `camera_unavailable` | [c0.java:100](../../.reference/android-decompiled/sources/w6/c0.java#L100) · [c0.java:113](../../.reference/android-decompiled/sources/w6/c0.java#L113) | — | — |
| `clipboard_image` | — | [Listener:6198](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6198) | data, mime |
| `clipboard_sync` | [z4.java:246](../../.reference/android-decompiled/sources/t6/z4.java#L246) · [z4.java:463](../../.reference/android-decompiled/sources/t6/z4.java#L463) | [Listener:6021](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6021) | text |
| `clipboard_sync_pref` | [z4.java:496](../../.reference/android-decompiled/sources/t6/z4.java#L496) | — | — |
| `delete_icon` | [z4.java:191](../../.reference/android-decompiled/sources/t6/z4.java#L191) | — | — |
| `dismiss` | — | [Listener:6424](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6424) | key |
| `file_accepted` | [z4.java:356](../../.reference/android-decompiled/sources/t6/z4.java#L356) | [Listener:6159](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6159) | transferId |
| `file_declined` | [PingDropListener.java:6471](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6471) · [PingDropListener.java:6485](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6485) · [PingDropListener.java:6499](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6499) · [PingDropListener.java:6523](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6523) · [PingDropListener.java:6541](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6541) · [z4.java:339](../../.reference/android-decompiled/sources/t6/z4.java#L339) · [z4.java:388](../../.reference/android-decompiled/sources/t6/z4.java#L388) | [Listener:6008](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6008) | freeSpace, reason, required |
| `file_offer` | [z4.java:628](../../.reference/android-decompiled/sources/t6/z4.java#L628) | [Listener:6460](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6460) | files, totalSize, transferId |
| `file_transfer_cancelled` | [z4.java:279](../../.reference/android-decompiled/sources/t6/z4.java#L279) · [z4.java:406](../../.reference/android-decompiled/sources/t6/z4.java#L406) | [Listener:6442](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6442) | transferId |
| `file_transfer_complete` | [z4.java:269](../../.reference/android-decompiled/sources/t6/z4.java#L269) | [Listener:6418](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6418) | — |
| `handshake` | [PingDropListener.java:1341](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L1341) | — | — |
| `ip_handover` | — | [Listener:6228](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6228) | ip, lanBlocked, mask |
| `media_state` | [g0.java:104](../../.reference/android-decompiled/sources/w6/g0.java#L104) · [g0.java:128](../../.reference/android-decompiled/sources/w6/g0.java#L128) · [g0.java:180](../../.reference/android-decompiled/sources/w6/g0.java#L180) | — | — |
| `net_state` | [f5.java:349](../../.reference/android-decompiled/sources/t6/f5.java#L349) | — | — |
| `notification_removed` | [PingDropListener.java:5861](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L5861) | — | — |
| `open_url` | [OpenOnMacActivity.java:37](../../.reference/android-decompiled/sources/com/app/pingdrop/link/OpenOnMacActivity.java#L37) | — | — |
| `photo_unavailable` | [c0.java:440](../../.reference/android-decompiled/sources/w6/c0.java#L440) | — | — |
| `proximity` | [f5.java:261](../../.reference/android-decompiled/sources/t6/f5.java#L261) | — | — |
| `reply` | — | [Listener:6258](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6258) | appName, key, text |
| `reply_result` | [PingDropListener.java:6330](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6330) | — | — |
| `request_ip` | [PingDropListener.java:916](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L916) | — | — |
| `request_missing_icons` | — | [Listener:6347](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6347) | packages |
| `save_icon` | [j5.java:85](../../.reference/android-decompiled/sources/t6/j5.java#L85) | — | — |
| `server_shutdown` | — | [Listener:6066](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6066) | reason, repairing, userInitiated |
| `status` | — | [Listener:6117](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6117) | battery, charging |
| `wifi_lost` | [j5.java:119](../../.reference/android-decompiled/sources/t6/j5.java#L119) | — | — |
