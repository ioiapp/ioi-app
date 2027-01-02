# Trying walk-by on two iPhones

Both owners must be 18 or over. Allow about half an hour.

**Set up.** Install on both iPhones with [these steps](device-testing.md#3-install-on-your-iphone-and-watch), scheme **IOIApp** with the build configuration set to **Development** (no Watch needed). On each: **Set up IOI** as an adult (demo code `123456`), then **Open walk-by**, tick **I am 18 or older**, **Continue**, **Switch on**, and allow Bluetooth. Leave **Practice person** off and the screen open.

Only a press that finds nobody counts toward the three an hour.

| Do | Should happen |
|---|---|
| 1 m apart, both press **I like them** | Within a few seconds both show **You both pressed** with the same colour and word |
| Only one presses | The other shows nothing. About 65 seconds later the presser reads "No match. Walk-by can miss people, so this doesn't tell you why." |
| Walk past each other at normal pace, each pressing on the way (5 times) | A match on both. Note how often, and how often only one shows it |
| Lock one iPhone, the other presses | No match |
| Turn Bluetooth off with walk-by on | "Walk-by can't hear anyone" |

**Was it mutual?** Do this after the table, with walk-by closed on both iPhones and **Practice person** off. Wait 30 seconds between two logs on the same iPhone.

| Do | Should happen |
|---|---|
| On both: **Log an IOI**, **Was it mutual?**, then **I like them**. Compare, then **Same on both** | Nothing is on until **I like them**, which switches walk-by on and presses. Both show the same colour and word. On each, "Mutual" is under the entry on Today and on its own screen |
| One logs and presses as above. The other only taps **Open walk-by**, **Switch on**, **I like them**, then **Log it as an IOI** and **Same on both** | Each iPhone marks its own entry |
| Open walk-by without an entry and match, then tap **Log it as an IOI** twice, fast | It is logged once and **Same on both** still waits for its own tap |
| The second person starts when half of the first one's countdown is gone | A match on both. Note how many seconds were left |
| Tap **Don't mark it** on one | No "Mutual" on that iPhone. The other keeps its own answer |
| Press on one and tap **Close** at once, then press on the other | No match on either |
| Press on one, lock it, unlock it before the countdown ends, then press on the other | A match on both |
| Only one presses | The other shows nothing, and nothing is marked |
| Turn Bluetooth off, log, **Was it mutual?**, **I like them** | "Walk-by can't hear anyone", and no press is used up. With Bluetooth back on, press again |
| Open a marked entry and tap **Remove**, or delete it | "Mutual" goes |

The first press ever also asks for Bluetooth. To see that, delete the app from one iPhone and set it up again: after **Allow** the countdown should start by itself, at the full time.

**Signal strength**, for `nearRSSI` in [Tuning.swift](../Packages/WalkBy/Sources/WalkBy/Tuning.swift). Keep one iPhone on the cable, running from Xcode, and switch walk-by on on both. Xcode's console prints `walk-by signal -63` a few times a second. Nothing after 30 seconds? Only one of the two reads it, so put the other iPhone on the cable. Stand at 1, 2, 3, 5 and 10 m for 20 seconds each, facing each other, then again with your back to the other person. Write down the middle value of each. Set `nearRSSI` a little below the middle value at the farthest distance that should still match (more negative means farther).

**Write down:** date, both iPhone models and iOS versions, distance, seconds from the second press to the match, what each screen said, and the signal values.
