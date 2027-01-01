# Trend Cloud

See what people are talking about across the Fediverse. Trend Cloud shows the hashtags, words, names and phrases that are trending on the servers you choose, as a word cloud or a list. It's an app for iPhone, iPad and Mac.

<p align="center">
<img src="Images/cloud.jpg" width="480" alt="A word cloud on Christmas Day 2026. The biggest entries are #HarryPotter, #40C3 and OpenAI, then #FensterFreitag, #Christmas, DHS, #JoinIn, #ChristmasEveABook and #Finland, with about 30 smaller ones below. Entries that are rising fast are red with an arrow pointing up.">
</p>

> **Can I get it now?** Not from the App Store or TestFlight yet: the app is still being developed. It will be free. Until then you can [build it yourself](#build-it-yourself) with Xcode.

## Trends

Trend Cloud combines the trends of several servers. The more accounts mention something, the bigger it is. Red with an arrow means it's rising fast. You can look at the last 6 hours, 24 hours or 7 days, and at hashtags, words or both.

Tap an entry to see the headlines and posts behind it.

<table>
<tr><td>The list shows how many accounts mentioned each entry.</td></tr>
<tr><td><img width="400" src="Images/list.jpg" alt="The list view, titled Last 24 hours, most mentioned first. 1: #HarryPotter, 1,534 accounts. 2: #40C3, 1,201 accounts. 3: OpenAI, 1,143 accounts. 4: #FensterFreitag, 651 accounts, rising fast. 5: #Christmas, 545 accounts and 3 Lemmy posts. The list goes on below."></td></tr>
<tr><td>An entry's page, with its headlines. Posts follow below.</td></tr>
<tr><td><img width="400" src="Images/word-page.jpg" alt="The page for #Linux: 110 accounts, 1 Friendica headline. Buttons: Open in, and Post with #Linux. Two headlines: Google finds year-old Anacron backdoor affecting Debian, Ubuntu, Kali Linux, from BleepingComputer, shared by 4 accounts; and 1Password to ditch corporate Linux devices after bogus job interview led to breach, from theregister on Friendica."></td></tr>
</table>

Trends can come from:

- **Mastodon**: hashtags and headlines
- **Friendica**: hashtags and headlines
- **Misskey, Sharkey** and similar servers: hashtags
- **Lemmy**: the day's top posts, as headlines (off until you switch it on)

## Find servers

Browse Servers helps you find servers with more of what interests you. Search by name, topic or description, or filter by language, topic and size. A server's page shows what's trending there, how many people are active, and whether one of your sources blocks or limits it. You can read many servers' local timelines without an account, so you can look around before choosing one to join.

<table>
<tr><td>Browse Servers</td></tr>
<tr><td><img width="400" src="Images/browse-servers.jpg" alt="Browse Servers, with filters for language, topic and size. Suggested for trend ranking: mastodon.social, infosec.exchange, mastodon.world and social.vivaldi.net, each with a short description and how many people are active a month. Below: 374 servers, largest first, and a search field."></td></tr>
<tr><td>A server's page</td></tr>
<tr><td><img width="400" src="Images/server-details.jpg" alt="The page for mastodon.social: The original server of Mastodon, operated by Mastodon GmbH for the common good. A note says mastodon.art keeps this server's posts out of its public timelines. Active in a month: 306,584. Accounts: 921,100. Language: English. Topic: General. New accounts: join right away. Below are links to its local timeline and to the rules and sign-up on its website."></td></tr>
</table>

## Read and post

The Sources view has the local timeline of each server you've added. Logging in is optional. With a Mastodon account you also get your home feed, and you can:

- post, reply, boost, favorite and vote in polls
- write threads and polls, add photos or a video with alt text, save drafts, and edit or delete your posts
- follow, mute, block and report
- use several accounts, and choose which one to act with
- see your notifications, with the number of unread ones for each account

### Notifications can be late on iPhone and iPad

Trend Cloud has no server of its own that could send you notifications the moment something happens. The app asks your Mastodon servers itself:

- **iPhone and iPad:** while the app is closed, iOS decides when it may check. Notifications can come hours late, or not until you open the app. Try not to swipe the app away in the app switcher: iOS can then stop the checks until you open it again. With the Trend Cloud widget on your Home Screen, the widget checks too. Opening it always checks right away.
- **Mac:** the app checks every 5 minutes while it's running.

If you need to know right away, keep notifications switched on in another Mastodon app as well.

<table>
<tr><td>Sources, dark mode</td></tr>
<tr><td><img width="400" src="Images/sources.jpg" alt="The Sources view in dark mode. gluck.cc has a local timeline, the home feeds of five accounts, Add account, and a switch named Count its trends. journa.host and fediscience.org follow."></td></tr>
<tr><td>Sources, light mode (made-up servers)</td></tr>
<tr><td><img width="400" src="Images/sources-light.jpg" alt="The Sources view in light mode, with three made-up servers: rivertown.example with a local timeline and the home feeds of anna and ben, then garden.example and harbor.example."></td></tr>
<tr><td>A local timeline (made-up posts)</td></tr>
<tr><td><img width="400" src="Images/timeline-light.jpg" alt="A local timeline in light mode, with made-up posts. Maya posted a picture of mist over a river at sunrise, with 1 reply, 6 boosts and 23 favorites. Theo's reply is indented below it. Then a poll by Theo about a name for the library's reading corner, with three choices, Vote and See Results."></td></tr>
</table>

## Accessibility

- VoiceOver reads the cloud from most to least mentioned, and splits hashtags into words.
- At the largest text sizes, the list appears instead of the cloud. The Mac app has its own text size buttons.
- Colors always come with an arrow or words, and were checked for color blindness.
- When you add a photo without alt text, the app reminds you before posting. It can also outline images without alt text in feeds.

## Privacy

- The app doesn't collect any data. It talks directly to the servers you use, plus public lists of servers to browse.
- Your logins are kept in the Keychain on your device.
- Your reading position in feeds can sync between your devices through your own iCloud.
- The app is careful not to burden servers: it limits how often it asks them for anything.

## Build it yourself

You need a Mac with Xcode 27. The app runs on iOS 27, iPadOS 27 and macOS 27.

1. Clone this repository and open `TrendCloud.xcodeproj`.
2. Choose the TrendCloud scheme and an iPhone simulator, then Run.

To run it on your own iPhone, choose your own team under Signing & Capabilities for each target, and change the bundle identifiers and the App Group (`group.cc.gluck.trendcloud`) to your own.

To try posting and voting without a real account, add `-demo YES -openHome anna@demo.example` to the scheme's launch arguments. The app then opens the home feed of a made-up account on a pretend server.

Most of the logic is in a Swift package with its own tests:

```
cd Packages/TrendsKit
swift test
```

There is also an Apple Watch app in the project. It hasn't been tested on a real watch yet.

## Credits and license

The servers in Browse Servers come from [joinmastodon.org](https://joinmastodon.org/servers), and from [FediDB](https://fedidb.com) (CC BY 4.0) for those that aren't on its list.

Trend Cloud is available under the [MIT License](LICENSE).
