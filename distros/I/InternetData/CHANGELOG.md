# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff. Releases before 1.6.1 are described by their release commits.

## 2.6.2 - 2026-12-30

### Fixes

- Refuse a base URL with an @ anywhere past its host ([`3ea132f`](https://github.com/internetdata/sdk-perl/commit/3ea132fa325b9f39716c9a4d447943af1e0dfb6f))
- Refuse a base URL whose port is no number from 1 to 65535 ([`e82f467`](https://github.com/internetdata/sdk-perl/commit/e82f467ee3ed94c6d4314ab703cdd634c55d10c1))
- Send a base URL's login that isn't ASCII as its UTF-8 bytes ([`a154784`](https://github.com/internetdata/sdk-perl/commit/a1547848f15ee67a98ef7256ae0730f092d05365))
- Give each call its own copy of a cached answer ([`f00ce89`](https://github.com/internetdata/sdk-perl/commit/f00ce899a8a1bf21e16b9e5e7bb17836326d86bc))
- Take an address with a leading zero as none on every system ([`ed646e1`](https://github.com/internetdata/sdk-perl/commit/ed646e1ceaaccbebe61dba3280d476dcdd269e1f))
- Take the published spec of 2026-12-29: new words for a low ISP proxy confidence ([`d3c4733`](https://github.com/internetdata/sdk-perl/commit/d3c4733b047e43a88f42e4e8c086d281a315a4dc))

## 2.6.1 - 2026-12-29

### Fixes

- Refuse a base URL whose password holds a raw / ([`f134b86`](https://github.com/internetdata/sdk-perl/commit/f134b86952a4b6ca8ccdc80f1ebe8809aaa30201))
- Refuse an @ in a base URL's path after a host with no dot ([`fa291a8`](https://github.com/internetdata/sdk-perl/commit/fa291a8e0a16a0b2d58fc50fc9551bbb1078579b))
- Refuse a base URL with a port past 65535 ([`df6da5c`](https://github.com/internetdata/sdk-perl/commit/df6da5c4ee52cc0910288638cd7a6d3402c5dd4f))
- Answer a batch holding a lone surrogate, and leave no lookup waiting ([`0cc57b2`](https://github.com/internetdata/sdk-perl/commit/0cc57b2897aed780ae762c5c6a3233948a9b230f))
- Keep a key passed as an option name out of the error ([`af6b651`](https://github.com/internetdata/sdk-perl/commit/af6b651aa98ba233cc5d7472afc89884fc495c61))

## 2.6.0 - 2026-12-28

### Features

- Say how a residential or mobile proxy matched the address, in match ([`46cf19b`](https://github.com/internetdata/sdk-perl/commit/46cf19b3d831bb8f0c73ba56c0eae3c7389ef9f7))

### Fixes

- HTTPS proxy: a download is not cut off, a call's timeout is its own ([`b07cca1`](https://github.com/internetdata/sdk-perl/commit/b07cca1b356d862257e9e5ad370d34d714c91b1b))
- HTTPS proxy: hold the handshake and a client with no timeout to the call's ([`23a2ef1`](https://github.com/internetdata/sdk-perl/commit/23a2ef1326a50afd86010a97a1c259d6b6b3dd93))
- Require Mojolicious 9.56, which keeps a proxy's password from the API ([`c1049d6`](https://github.com/internetdata/sdk-perl/commit/c1049d660850ed6694d7d912aef1da9404790c23))
- Keep over-long batch lines from failing the addresses sent with them ([`a29c848`](https://github.com/internetdata/sdk-perl/commit/a29c848301bdd22686d516843d74038a50a780e9))

## 2.5.1 - 2026-12-27

### Fixes

- Refuse an answer that leaves out a required member that may be null ([`b276d2f`](https://github.com/internetdata/sdk-perl/commit/b276d2f73a8b5fdcb41a21e8e02388f4721e3000))
- Refuse a base URL with a backslash before its @ ([`abff1c1`](https://github.com/internetdata/sdk-perl/commit/abff1c1fc6211d32a8fab539a0a0c622065ff9b8))
- Refuse a backslash login holding a /, and a socket URL's too ([`bf8f944`](https://github.com/internetdata/sdk-perl/commit/bf8f9449328c2804f452402534c565eb482579ed))

## 2.5.0 - 2026-12-26

### Features

- Spec 2026.12.25: a place's region, and how precise its point is ([`4cad201`](https://github.com/internetdata/sdk-perl/commit/4cad20146ddcdc533365c7fc372de3738896a493))

### Fixes

- Refuse a base URL with an @ in its query or fragment too ([`40f898d`](https://github.com/internetdata/sdk-perl/commit/40f898d857eac1424cd47aed187b82357eee6f23))
- Refuse a base URL whose login holds an unescaped @, /, ? or # ([`8e7b52d`](https://github.com/internetdata/sdk-perl/commit/8e7b52d0e6ba6162026369c155426da14ff86620))
- A dump of the client shows neither the API key nor a base URL's login ([`904efa0`](https://github.com/internetdata/sdk-perl/commit/904efa02da6394d603c60475ce2258f252063e4c))
- Lookup: a null anywhere but a place's coordinates is a server_error ([`a5e5009`](https://github.com/internetdata/sdk-perl/commit/a5e5009da183e4b13f8ebab61da24d648ecc674d))
- Batch: an entry holding a NUL no longer reads another address's cached answer ([`7c21715`](https://github.com/internetdata/sdk-perl/commit/7c21715cc91f2e25408e7b37dafa5c35226ced81))
- lookup: the refusal of text that is no IP address no longer repeats it ([`67958be`](https://github.com/internetdata/sdk-perl/commit/67958be60681a41f0ac48036190bd5df7eedbbf4))
- is_bogon: text holding a NUL is no address ([`6d93d7e`](https://github.com/internetdata/sdk-perl/commit/6d93d7e2e7503cf9a9e0735626b6ca6a1871a2f2))

## 2.4.5 - 2026-12-25

### Fixes

- Download: a redirect to no URL is a retried server_error ([`3a3576a`](https://github.com/internetdata/sdk-perl/commit/3a3576aeb892bcbb96f5b7e7a8ec5baf091d4acc))

## 2.4.4 - 2026-12-24

### Fixes

- Download: a 204 from object storage is a retried server_error ([`877b875`](https://github.com/internetdata/sdk-perl/commit/877b875c976d68272ae36444c76758f0d54fb02f))
- Download: a failed close or rename is an InternetData::Error ([`9d02344`](https://github.com/internetdata/sdk-perl/commit/9d023443a5b6663f9e0349ce21d5de4336310ff7))
- Refuse a base_url that is no http or https URL ([`df833a7`](https://github.com/internetdata/sdk-perl/commit/df833a74835d98097acf4ae3a9fb8ec13f9f69e1))
- is_bogon: take an object that prints as an address, as lookup does ([`dac1efb`](https://github.com/internetdata/sdk-perl/commit/dac1efbf6b3bb28b194921b353d792c9a552f7c1))

## 2.4.3 - 2026-12-24

### Fixes

- Lookup: require the country and RPKI status of an answer's AS ([`7e5e98d`](https://github.com/internetdata/sdk-perl/commit/7e5e98dd368841609269aeced1552638fcf5e0fb))
- Refuse a cache size or lifetime that is not a number from 0 ([`f1e9c60`](https://github.com/internetdata/sdk-perl/commit/f1e9c60488155e6a81f2f3ea595a1546398cbb75))
- Download: a write that fails part way fails the call with its reason ([`f504a57`](https://github.com/internetdata/sdk-perl/commit/f504a574f8e82ecd2c01110f42e0999f09023ff4))
- Batch: a null entry is that address's error alone ([`2c27619`](https://github.com/internetdata/sdk-perl/commit/2c27619f095b45287b62b6a40e2ec804bd06224b))
- Lookup: send an address as its UTF-8, and refuse a reference ([`3696a8b`](https://github.com/internetdata/sdk-perl/commit/3696a8b35e38c169661ecc8bca2b58d8ef036199))

## 2.4.2 - 2026-12-23

### Fixes

- Cache: one entry for every spelling of an IPv6 address ([`c97c554`](https://github.com/internetdata/sdk-perl/commit/c97c55484b5c5345e6f12fb12eb45eea0173da99))
- Judge a zoned IPv6 address without its zone ([`a49c528`](https://github.com/internetdata/sdk-perl/commit/a49c528300abc582e979366cd8e0322b5bf65155))
- Spec 2026.12.22.2: a spent quota, and is_tor as any Tor node ([`c44369c`](https://github.com/internetdata/sdk-perl/commit/c44369cb52d356ee14fc8eead268b7dc6399e299))
- Spec 2026.12.22: the 429 for keyless lookups, and how sure a confidence is ([`e789ee9`](https://github.com/internetdata/sdk-perl/commit/e789ee97a9ff3c74055d426c1dcb5d9680022b98))
- Re-pin the spec to 2026.12.19: other_origins items are int64 ([`2493b79`](https://github.com/internetdata/sdk-perl/commit/2493b79f8bf341f3356dbe85d7ae3ed64966251f))

## 2.4.1 - 2026-12-16

### Fixes

- Wait out a device sign-in's interval or lifetime in pieces, never as one timer ([`e3805d7`](https://github.com/internetdata/sdk-perl/commit/e3805d70c53d6afe12fd1b8b49bff02165e17de1))

## 2.4.0 - 2026-12-16

### Features

- Read IP Place: is_place and place, whose point is undef when the API sends null ([`9c108a7`](https://github.com/internetdata/sdk-perl/commit/9c108a789ce2c07caa7b2413c8dfabdc26629e8e))

### Fixes

- A capped answer's message reads: this organization's quota is used up; this answer has the basics ([`08a85ff`](https://github.com/internetdata/sdk-perl/commit/08a85ff3fce08c6d8600178799c6c6fb2cf075ec))
- Spec 2026.12.16: IP Place's is_place and place ([`ab6cfb7`](https://github.com/internetdata/sdk-perl/commit/ab6cfb7dec7da870f3f11abf90024c7876a3267b))

## 2.3.1 - 2026-12-15

### Fixes

- A JSON answer is bounded, its inflated bytes included ([`ff698e7`](https://github.com/internetdata/sdk-perl/commit/ff698e7685b43f053101d01c0e6044c1647acea9))
- Spec 2026.12.14.2: what a paid plan answers, with no plan named ([`287c350`](https://github.com/internetdata/sdk-perl/commit/287c35052eaab50e88201bb59a27a0758eb5fe98))
- README: a paid plan, at the volume you need, with no plan named ([`405217e`](https://github.com/internetdata/sdk-perl/commit/405217e882117871df75f74d011cfe090fd3dc8d))

## 2.3.0 - 2026-12-11

### Features

- Read the domains an organization's IP ranges are listed under: ip_ranges.domains and a range's domain ([`fe81ab5`](https://github.com/internetdata/sdk-perl/commit/fe81ab52bc4f91491cd44724184b91b352d6f499))

### Fixes

- Spec 2026.12.06: is_pubproxy names its 90-day window; list and downloads document a 503 ([`392c0a1`](https://github.com/internetdata/sdk-perl/commit/392c0a1bb3595dc9275dc3a91ebcfe99f1392466))

## 2.2.0 - 2026-12-05

### Features

- Read whether an address is an ISP proxy: is_ispproxy and ispproxy ([`e435647`](https://github.com/internetdata/sdk-perl/commit/e435647350e3d6d8f8bc0c79a1bb65fc948487cd))

### Fixes

- Docs: a free key answers the basics on its quota, and examples pass a key ([`057432e`](https://github.com/internetdata/sdk-perl/commit/057432e1f9a3d762e0c82c0910917a91ea865693))

## 2.1.0 - 2026-12-03

### Features

- Add reverse_ip, reverse_asn, reverse_ns, reverse_mx and a domain's company; deprecate hosted_domains and cohosted_domains ([`5c45c6e`](https://github.com/internetdata/sdk-perl/commit/5c45c6e2264c3b7f9c6ade1fa30b2b91554a14f2))

## 2.0.0 - 2026-11-29

### Breaking changes

- Raise quota_exceeded on a capped answer, with the answer as its result ([`6ca7669`](https://github.com/internetdata/sdk-perl/commit/6ca7669a2a4297c49d9e7b6b6d968b14c9afc23a))
- Drop trial_expired: cap_reached says a key's answer has the basics ([`e54b737`](https://github.com/internetdata/sdk-perl/commit/e54b73701ea1ca9d336d37aae130886f5bfc4977))

### Fixes

- Re-pin the spec to 2026.11.29: cap_reached on every answer to a key ([`3b36451`](https://github.com/internetdata/sdk-perl/commit/3b364511cbee223066e052e4fe5e7d1579d7d689))

## 1.22.0 - 2026-11-29

### Fixes

- Read a lookup answer without company or abuse ([`7e15350`](https://github.com/internetdata/sdk-perl/commit/7e1535070d26331a57fa963a3d54dd55555df2bc))
- README: what a lookup without a key answers ([`b04651a`](https://github.com/internetdata/sdk-perl/commit/b04651afae82e5c67f88e51148075a9c1aeaef56))

## 1.21.0 - 2026-11-26

### Fixes

- Read a keyless answer without the bot, carrier, satellite and service flags ([`3feeed6`](https://github.com/internetdata/sdk-perl/commit/3feeed685d38b69dbbdbd23aa819644b32f7ecc2))

## 1.20.0 - 2026-11-25

### Features

- Send the user agent of the request you are deciding on with a lookup ([`17d3b50`](https://github.com/internetdata/sdk-perl/commit/17d3b506a612647c01ada13f6cfbf27f01d80041))

### Fixes

- Re-pin the spec to 2026.11.25: the Data plan, a key per quota ([`4cf849f`](https://github.com/internetdata/sdk-perl/commit/4cf849f52832054b905db7e176684ed8d4f4c983))

## 1.19.0 - 2026-11-24

### Features

- Refuse a first_seen or last_seen that is no YYYY-MM-DD date ([`b909b43`](https://github.com/internetdata/sdk-perl/commit/b909b43a787363fe91dcac054305cd3002f51718))

## 1.18.2 - 2026-11-23

### Fixes

- Require Mojolicious 9.48, past two advisories in its CSRF helpers ([`643431e`](https://github.com/internetdata/sdk-perl/commit/643431eedd547c1f121d7c55e9c4f73bc28940e7))

## 1.18.1 - 2026-11-23

### Fixes

- Re-pin the spec to 2026.11.22: a bot's provider for an unverified address ([`d59300d`](https://github.com/internetdata/sdk-perl/commit/d59300d8add7a81a43a15d85f7d2c7e8fcf1d1a5))

## 1.18.0 - 2026-11-22

### Features

- Read is_bot on every answer, and a paid answer's bot ([`70ad2e1`](https://github.com/internetdata/sdk-perl/commit/70ad2e1904909d59754863adac45ae6e4c528abe))

## 1.17.1 - 2026-11-21

### Fixes

- Re-pin the spec to 2026.11.20 as republished: 64-bit AS numbers, and the AS's country and RPKI status required ([`d874f19`](https://github.com/internetdata/sdk-perl/commit/d874f19e4a5f3a9f22ff946b001261effa872f2c))

## 1.17.0 - 2026-11-20

### Features

- Read a paid domain answer's hosting, co-hosted domains, home page, redirects and backlinks ([`0cdf445`](https://github.com/internetdata/sdk-perl/commit/0cdf44564ffbdaade0aaa6ed61c762ce5f68fba0))

## 1.16.3 - 2026-11-20

### Fixes

- Re-pin the spec to 2026.11.20: the trial without a count, and no per-minute limit ([`230bc5b`](https://github.com/internetdata/sdk-perl/commit/230bc5b3c51dfa445252a55d284f538ecf2c5df2))

## 1.16.2 - 2026-11-19

### Fixes

- Cache a spent trial's or a reached cap's answer for a minute at most ([`71623ba`](https://github.com/internetdata/sdk-perl/commit/71623bace765545943aa9126cdeb512c3900d5d4))

## 1.16.1 - 2026-11-18

### Fixes

- Re-pin the spec to 2026.11.17 as republished: KEY_OVER_HTTP on the account 403 ([`06da942`](https://github.com/internetdata/sdk-perl/commit/06da9420f191d28a9564a7e81884e8aea3cc7e8f))

## 1.16.0 - 2026-11-17

### Features

- Read cap_reached on a paid answer past its overage cap ([`3b656e8`](https://github.com/internetdata/sdk-perl/commit/3b656e80a5dd8109772ff5319e4cd2ee379efe5e))

## 1.15.0 - 2026-11-16

### Features

- Read an AS's rank, neighbors and hosted domains, and the plan's name ([`91d60c0`](https://github.com/internetdata/sdk-perl/commit/91d60c0dbdae7ca730b8203ebdacc9fc803bdfb1))

## 1.14.0 - 2026-11-15

### Features

- Read hosted_domains' 10 most popular domains ([`8944313`](https://github.com/internetdata/sdk-perl/commit/894431347e45d2ac7ad2c77dc5bd4a90befe5084))

## 1.13.1 - 2026-11-14

### Fixes

- Re-pin the spec to 2026.11.13 as republished: the ip.lookup scope 403 ([`efc4d1a`](https://github.com/internetdata/sdk-perl/commit/efc4d1ac76d5355836b218b6f82af99c8db9e098))

## 1.13.0 - 2026-11-13

### Features

- Look up an address, an AS or a domain, on api.internetdata.io ([`948a230`](https://github.com/internetdata/sdk-perl/commit/948a2304ebe8f83bed0738ba8b853b52b7321d24))

### Fixes

- Re-pin the spec to 2026.11.13: the lookups and the entitlement ([`e1103d9`](https://github.com/internetdata/sdk-perl/commit/e1103d9f53b5044f518d506cbfe99a88264a0818))

## 1.12.1 - 2026-11-09

### Fixes

- Re-pin the spec to 2026.11.08: the token and revoke descriptions ([`008c498`](https://github.com/internetdata/sdk-perl/commit/008c498e2d3d61952ec40d2153caf2dd44e26fad))
- Say how far a short transfer got under Mojolicious 9.54 too ([`4a873d8`](https://github.com/internetdata/sdk-perl/commit/4a873d884b2bddffaac77760f982c1132731a70a))

## 1.12.0 - 2026-11-07

### Features

- Download a named build: download_url, download and download_bytes take build ([`ab10310`](https://github.com/internetdata/sdk-perl/commit/ab10310794abd214a032af61092d7e7efd2007ee))

## 1.11.7 - 2026-11-06

### Fixes

- Re-pin the spec to 2026.11.05: the download's build parameter ([`e4c3e33`](https://github.com/internetdata/sdk-perl/commit/e4c3e3352fed6f8100bbf72240c2613640cfe870))

## 1.11.6 - 2026-11-05

### Fixes

- End a device poll once its wait runs to the deadline, NaN included ([`9888124`](https://github.com/internetdata/sdk-perl/commit/9888124308d5ca7ac35bf8f2e2c514b8785f981e))

## 1.11.5 - 2026-11-03

### Fixes

- Re-pin the spec to 2026.11.02: ID and IDs in its descriptions ([`fe87a5e`](https://github.com/internetdata/sdk-perl/commit/fe87a5ebfcc7ccd4578e2ca6cd3da3777915e917))
- Write ID and IDs in prose, never id or ids ([`60a8dd2`](https://github.com/internetdata/sdk-perl/commit/60a8dd22acc8ae97dc4d269c4aafa88e501658a8))

## 1.11.4 - 2026-10-29

### Fixes

- Refuse a date or date-time member that is not RFC 3339 ([`933a608`](https://github.com/internetdata/sdk-perl/commit/933a608dd7d59bef47720648b2c5e5aa39041247))

## 1.11.3 - 2026-10-24

### Fixes

- Refuse a bad retries or a key past U+00FF; require checksum ID and format ([`69a809e`](https://github.com/internetdata/sdk-perl/commit/69a809e762c94295c576efed2039a81c2241dc24))

## 1.11.2 - 2026-10-21

### Fixes

- Re-pin the spec to 2026.10.21: a 403 for a refused address ([`8c136db`](https://github.com/internetdata/sdk-perl/commit/8c136db4aae781f2c8d7dd0ed8cf18442f8caba0))

## 1.11.1 - 2026-10-18

### Fixes

- Re-pin the spec to 2026.10.18: client_id_issued_at is int64 ([`7f8807d`](https://github.com/internetdata/sdk-perl/commit/7f8807db365f3036d5bec7e873622dc24674509b))

## 1.11.0 - 2026-10-18

### Features

- Add oauth->register, for RFC 7591 dynamic client registration ([`8ed4586`](https://github.com/internetdata/sdk-perl/commit/8ed4586060b418faee13930f43d13fb528f67795))

## 1.10.1 - 2026-10-17

### Fixes

- Refuse a database answer whose member has the wrong type ([`c4d8144`](https://github.com/internetdata/sdk-perl/commit/c4d81447a5deea913497e32e2bb1967a94ae6325))

## 1.10.0 - 2026-10-17

### Features

- Integration: pass over a licensed file past the CI budget ([`296d85f`](https://github.com/internetdata/sdk-perl/commit/296d85fdebfa9b216630447e840e6e4e53a52ef8))
- Re-pin the spec to 2026.10.16: dynamic client registration ([`504d5e9`](https://github.com/internetdata/sdk-perl/commit/504d5e96bc85b2b6b9e39e2d43b212f89ce945f9))

## 1.9.5 - 2026-10-16

### Fixes

- Re-pin the spec to 2026.10.15: three descriptions in US spelling ([`597760d`](https://github.com/internetdata/sdk-perl/commit/597760d6628d5a00de9eddc21b148a9357d73276))

## 1.9.4 - 2026-10-15

### Fixes

- Retry an unreadable answer to OAuth discovery and device authorization ([`ef9459a`](https://github.com/internetdata/sdk-perl/commit/ef9459ad20e61330e7a713f6c0c91c2f4ac08fed))

## 1.9.3 - 2026-10-13

### Fixes

- Re-pin the spec to 2026.10.13: Open databases come with a license ([`b3a2373`](https://github.com/internetdata/sdk-perl/commit/b3a23737bad936588b9e2d03876ec76627fc0727))

## 1.9.2 - 2026-10-11

### Fixes

- Read Retry-After as digits or an RFC 9110 date in GMT, nothing else ([`d85cdbe`](https://github.com/internetdata/sdk-perl/commit/d85cdbed725ffa537dba13b02e1e5f99ecc240dd))
- Trim the key and refuse a control character in it; require metadata's ID ([`82389e0`](https://github.com/internetdata/sdk-perl/commit/82389e0a975a342ae6e939f1bc3935968d0663f9))

## 1.9.1 - 2026-10-10

### Fixes

- Re-pin the spec to 2026.10.09: rotating a key needs apikeys.reveal ([`fc1e0f0`](https://github.com/internetdata/sdk-perl/commit/fc1e0f01c51a822279d5e13bee5f4ca518f27ff1))

## 1.9.0 - 2026-10-09

### Features

- Re-pin the spec to 2026.10.08, adding the Open databases' open flag ([`cb20799`](https://github.com/internetdata/sdk-perl/commit/cb20799d17e736d212f1544720dcd445288b2db8))

## 1.8.2 - 2026-10-07

### Fixes

- Raise a database answer missing what the call returns as server_error ([`8547698`](https://github.com/internetdata/sdk-perl/commit/854769899db6d73f7e4a1b52cf35d9057747eb13))

## 1.8.1 - 2026-10-04

### Fixes

- Re-pin the spec to 2026.10.03: metadata needs no license ([`f93c06e`](https://github.com/internetdata/sdk-perl/commit/f93c06ee940c6d77dd462ddfd39dbd9172fa4eb5))

## 1.8.0 - 2026-09-30

### Features

- Add the authorization code sign-in, with PKCE ([`0002d02`](https://github.com/internetdata/sdk-perl/commit/0002d028de057ab29d4bfed35022d6dd8578a376))

## 1.7.1 - 2026-09-29

### Fixes

- Read a timeout written as a string zero as no bound ([`2d5da60`](https://github.com/internetdata/sdk-perl/commit/2d5da600b6fb2a1afc885e3efe35c64cbff6d5bf))

## 1.7.0 - 2026-09-27

### Features

- Re-pin the spec to 2026.09.26, adding its evaluation-sample fields ([`1d53ef4`](https://github.com/internetdata/sdk-perl/commit/1d53ef46ab9f7ab91651bcd0b2e7cf4e23de7a0b))

## 1.6.1 - 2026-09-24

### Fixes

- Back off between retries, and end the poll's sleep at its deadline ([`94bfc22`](https://github.com/internetdata/sdk-perl/commit/94bfc2220222845a2bea46ea9c2d43fcedf8cbdf))
