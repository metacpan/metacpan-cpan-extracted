# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff. Releases before 3.3.2 are described by their release commits.

## 4.3.2 - 2026-12-30

### Fixes

- Keep a key passed as an option name out of the error ([`fb4ea0b`](https://github.com/vpndetection-io/sdk-perl/commit/fb4ea0bb2411567776d28999aec1949372917365))
- Keep a key passed as a format out of the error ([`fcc239f`](https://github.com/vpndetection-io/sdk-perl/commit/fcc239f7edddecd9e8d6d0b7fd2f7fae6bafa085))
- Answer a batch holding a lone surrogate, and leave no lookup waiting ([`017f78e`](https://github.com/vpndetection-io/sdk-perl/commit/017f78e49be5f595a52a620ba98bb3a63a0d84c9))
- Refuse a base URL whose port is not written in the digits 0 to 9 ([`8a426c0`](https://github.com/vpndetection-io/sdk-perl/commit/8a426c0c36cf163e23e2ff48de3b6b99e8047b35))

## 4.3.1 - 2026-12-29

### Fixes

- Refuse a base URL with an @ after its host ([`4bd0d50`](https://github.com/vpndetection-io/sdk-perl/commit/4bd0d500bb926b6d730c03ff4edd3164f683c9b0), [`84c3c11`](https://github.com/vpndetection-io/sdk-perl/commit/84c3c1113f06aee3c0568672640a4b06ecc868f6))
- Refuse a base URL with a port past 65535 ([`fbc01c2`](https://github.com/vpndetection-io/sdk-perl/commit/fbc01c24103981f8aff620e6b44e8402cf617cfc))

## 4.3.0 - 2026-12-28

### Features

- Say how a residential or mobile proxy matched the address, in match ([`60415d2`](https://github.com/vpndetection-io/sdk-perl/commit/60415d293eb3a98dbef35fb5d07478954c33ad7d))

### Fixes

- Keep over-long batch lines from failing the addresses sent with them ([`59bb935`](https://github.com/vpndetection-io/sdk-perl/commit/59bb935dd73fdea9f605b3e729fe2039676ade0b))
- HTTPS proxy: a call's own timeout is its own ([`5a2d65b`](https://github.com/vpndetection-io/sdk-perl/commit/5a2d65ba3f3b11f888bd8867cc13b962a773e6d4))

## 4.2.3 - 2026-12-27

### Fixes

- Require Mojolicious 9.56, which keeps a proxy's password from the API ([`46bdce0`](https://github.com/vpndetection-io/sdk-perl/commit/46bdce06769091ce8674c5630a513d26e3c6c687))
- Refuse a base URL whose login holds an unescaped backslash ([`452bea8`](https://github.com/vpndetection-io/sdk-perl/commit/452bea8f301fd2a67f2900f239e0ca4a91903815))
- Let a download through an HTTPS proxy outlast the timeout again ([`20e2fbf`](https://github.com/vpndetection-io/sdk-perl/commit/20e2fbfaacb63087236945285c79d92778da5cc0))

## 4.2.2 - 2026-12-27

### Fixes

- Lookup: a null anywhere in an answer is a server_error ([`1963e98`](https://github.com/vpndetection-io/sdk-perl/commit/1963e988f16f57b6970d0c98a103471d9b9adb16))
- A dump of the client shows neither the API key nor a base URL's login ([`e3291f8`](https://github.com/vpndetection-io/sdk-perl/commit/e3291f8225abd8916473154d69f8dd7d2bc123fb))
- Refuse a base URL whose login holds an unescaped @, /, ? or # ([`9642f26`](https://github.com/vpndetection-io/sdk-perl/commit/9642f26ad8595ea6175e59a718d9717dfed6de85), [`5306c99`](https://github.com/vpndetection-io/sdk-perl/commit/5306c997f305d55b88b354dfe55a22750fde0a00))

## 4.2.1 - 2026-12-26

### Fixes

- Refuse an answer that leaves out a required member that may be null ([`ceedfe9`](https://github.com/vpndetection-io/sdk-perl/commit/ceedfe9859d5e26eaa43062e896236c9e3c3c530))

## 4.2.0 - 2026-12-25

### Fixes

- lookup: refuse text that is no IP address, with nothing sent ([`68aeffe`](https://github.com/vpndetection-io/sdk-perl/commit/68aeffecc9846089c6e79ea22cee71a394576f94))
- is_bogon: text holding a NUL is no address ([`bb01aed`](https://github.com/vpndetection-io/sdk-perl/commit/bb01aed1168d50c0056b29fca6671a5067f37adf))
- Lookup: a null in place of an object or a list is a server_error ([`d84c2d9`](https://github.com/vpndetection-io/sdk-perl/commit/d84c2d99e12ab6d780eb5f7f38440f5faad1eb61), [`8bc74d0`](https://github.com/vpndetection-io/sdk-perl/commit/8bc74d0cdf696c85f69030529eed9f9cf8ce965c))

## 4.1.4 - 2026-12-24

### Fixes

- Download: a failed close or rename is a VPNDetection::Error ([`8d5fefd`](https://github.com/vpndetection-io/sdk-perl/commit/8d5fefd39d275bcf940f6cb13994986be84eaaa4))
- Download: a 204 from object storage is a retried server_error ([`4c358f0`](https://github.com/vpndetection-io/sdk-perl/commit/4c358f01a5c127fe87c3252b244e9b12d4f10308))
- Download: a redirect to no URL fails with the library's own message ([`08b6ea8`](https://github.com/vpndetection-io/sdk-perl/commit/08b6ea8a99b5be387825c9dd9d458edfaab4a2d4), [`b3a0380`](https://github.com/vpndetection-io/sdk-perl/commit/b3a0380450e6593a970b98a828c614fc85cc43e3))
- Refuse a base_url that is no http or https URL ([`721ce73`](https://github.com/vpndetection-io/sdk-perl/commit/721ce73decafdf80fb822a53e9f7be6a9f84be26), [`a6e142b`](https://github.com/vpndetection-io/sdk-perl/commit/a6e142b3782bb343df1f71c0c5974135d4af4b62))
- is_bogon: take an object that prints as an address, as lookup does ([`23ee986`](https://github.com/vpndetection-io/sdk-perl/commit/23ee9864beff2fe0ef25983a7846b33fca4bb2f8))

## 4.1.3 - 2026-12-23

### Fixes

- Download: a write that fails part way fails the call with its reason ([`91a879a`](https://github.com/vpndetection-io/sdk-perl/commit/91a879ad1c8ec7d7427ecaf6c2b1be44bc9fab1f), [`671dfe4`](https://github.com/vpndetection-io/sdk-perl/commit/671dfe46d4e083a2dc71b81f7a81818030118835))
- Lookup: send an address as its UTF-8, and refuse a reference ([`814c96e`](https://github.com/vpndetection-io/sdk-perl/commit/814c96e3db4c1b86a0324d3467b4bb395303da84))
- Batch: a null entry is that address's error alone ([`6572474`](https://github.com/vpndetection-io/sdk-perl/commit/6572474d383e5c458575a883cf4defc5bc39a478))
- Wait out a device sign-in's interval or lifetime in pieces, never as one timer ([`f8ac8c3`](https://github.com/vpndetection-io/sdk-perl/commit/f8ac8c36970efc89808cf564d6811dcba718e8de))
- Spec 2026.12.22.2: a spent quota, in place of an allowance ([`ec429d2`](https://github.com/vpndetection-io/sdk-perl/commit/ec429d26306a30b97c09bfb03002dd7a7889e6ed))

## 4.1.2 - 2026-12-22

### Fixes

- Judge a zoned IPv6 address without its zone ([`986bcce`](https://github.com/vpndetection-io/sdk-perl/commit/986bcce2c55ac90a8cafb8ed31ec7ae0d558d429))
- Capped answer: say the organization's quota is used up ([`a1d8d56`](https://github.com/vpndetection-io/sdk-perl/commit/a1d8d56f0a70d44a19b4100e00b2f5067286b5bd))
- Spec 2026.12.22: the ISP proxy confidence levels reworded ([`1304f7b`](https://github.com/vpndetection-io/sdk-perl/commit/1304f7b5e9299a31296fec1fe1bc5296d960a9ef))

## 4.1.1 - 2026-12-15

### Fixes

- A JSON answer is bounded, its inflated bytes included, and Mojolicious 9.55 is the floor ([`51ecdb9`](https://github.com/vpndetection-io/sdk-perl/commit/51ecdb99e9e19e034d2c87be604d581d469c8cf5))
- Cache: one entry for every spelling of an IPv6 address ([`134e7c3`](https://github.com/vpndetection-io/sdk-perl/commit/134e7c3cc683252d509c442ea2dd08caefd2334a))
- Re-pin the spec to 2026.12.05.2: a proxy flag turns false 90 days after the last sighting ([`eccee8a`](https://github.com/vpndetection-io/sdk-perl/commit/eccee8ae27485b1ea803b9a1aab3f226254bdea8))
- Re-pin the spec to 2026.12.06: a public proxy flag turns false 90 days after the last sighting ([`8059582`](https://github.com/vpndetection-io/sdk-perl/commit/80595823aae46c07d9d11101a32eee0e6b6cc75a))
- Re-pin the spec to 2026.12.14: an ISP proxy's medium confidence names no confirmed seller ([`77172ae`](https://github.com/vpndetection-io/sdk-perl/commit/77172ae11d1053091fc356171584b96681a8d8c8))
- Re-pin the spec to 2026.12.14.3: a paid plan answers its own fields ([`9fab3d0`](https://github.com/vpndetection-io/sdk-perl/commit/9fab3d09a3aff9b357ea05305744bf0fff8d9244))
- Docs: a paid plan answers more fields, each plan its own ([`ae92ef6`](https://github.com/vpndetection-io/sdk-perl/commit/ae92ef6e017c3f718ff1785308961e7e0179104c))

## 4.1.0 - 2026-12-05

### Features

- ISP Proxy IP: is_ispproxy and ispproxy on every answer ([`eeef45a`](https://github.com/vpndetection-io/sdk-perl/commit/eeef45abdc31eda6f487b127e0c95e6d607111e6))

## 4.0.0 - 2026-11-29

### Breaking changes

- Raise quota_exceeded for an answer past the organization's allowance ([`b7bf4ca`](https://github.com/vpndetection-io/sdk-perl/commit/b7bf4cac6a577427b414fcc77c141d08e35b384d))
- Drop trial_expired and vpn.method ([`18fc1cb`](https://github.com/vpndetection-io/sdk-perl/commit/18fc1cb3f917c9308c0b585baad003044ae86046))

## 3.21.0 - 2026-11-29

### Features

- Read an answer without is_vpn, as a free key past the day's full answers gets ([`9bab53d`](https://github.com/vpndetection-io/sdk-perl/commit/9bab53d642db77f59fb557814fe89253755e21bb))

### Fixes

- Name the free plan and its day's full answers as the API does ([`b122f3a`](https://github.com/vpndetection-io/sdk-perl/commit/b122f3a16a8db28d4b72c93a5aafd4006a94cbbd))
- Say what can end a spent trial's cached answer ([`88140fe`](https://github.com/vpndetection-io/sdk-perl/commit/88140fedb60a3337dca95c396b52d5b6731a59b3))
- Re-pin the spec to 2026.11.27, and drop the renewed trial from a comment ([`27dff80`](https://github.com/vpndetection-io/sdk-perl/commit/27dff80a11813d47dcc33d3bf20f7a675351bc9f))

## 3.20.0 - 2026-11-27

### Features

- Read a keyless answer without the AS's type ([`f2c9688`](https://github.com/vpndetection-io/sdk-perl/commit/f2c968847416c4e36f4f10a244841e43c8f6333c))

## 3.19.1 - 2026-11-25

### Fixes

- Refuse a cache size or lifetime that is not a number from 0, as a NaN lifetime held every answer for good ([`ae85a8e`](https://github.com/vpndetection-io/sdk-perl/commit/ae85a8edeb4d3315b48e63748e8c56ddb1b8bcf3))
- Name the Data plan, not every paid plan, as the one that answers every field ([`19f9cc2`](https://github.com/vpndetection-io/sdk-perl/commit/19f9cc252dc7aa0ebea66e599e9eab6e43d2c098))
- README: one paid plan, Data; the entitlement example names it ([`f74caab`](https://github.com/vpndetection-io/sdk-perl/commit/f74caabc1411d33e17109e600451d03720e13929))
- Spec 2026.11.25: doc comments name a paid plan, the entitlement example the Data plan ([`178ea9b`](https://github.com/vpndetection-io/sdk-perl/commit/178ea9bd9cd0f79bee829b347a3b5b54312d11db))

## 3.19.0 - 2026-11-24

### Features

- Send the user agent of the request you are deciding on with a lookup ([`afb5a8f`](https://github.com/vpndetection-io/sdk-perl/commit/afb5a8fa0a10ea096a7e1ef0ef4427dc2b7df1db))

### Fixes

- Re-pin the spec to 2026.11.23: twelve service and bot members are days ([`b8a0679`](https://github.com/vpndetection-io/sdk-perl/commit/b8a0679fd132f8e3fb0aa9dc241acfe0fe0f27fb))
- Refuse a bot, SSH, SMTP, web, DNS resolver or BitTorrent day that is not a date ([`5fed1e0`](https://github.com/vpndetection-io/sdk-perl/commit/5fed1e0b4048e7eda9df9f04567506e7e093e5cf))

## 3.18.1 - 2026-11-23

### Fixes

- Require Mojolicious 9.48, past two advisories in its CSRF helpers ([`ed7027a`](https://github.com/vpndetection-io/sdk-perl/commit/ed7027a7db4924f4f4b1da99ea82906886b1604e))

## 3.18.0 - 2026-11-22

### Features

- Re-pin the spec to 2026.11.21: is_bot and bot, and the AS's required members ([`5eff463`](https://github.com/vpndetection-io/sdk-perl/commit/5eff4634eda6858165821e26bb384dd736767b7d))
- Read is_bot and bot on every answer ([`cb62cb2`](https://github.com/vpndetection-io/sdk-perl/commit/cb62cb29e661ad5e65b9eda584260277493fa2eb))

### Fixes

- Require the AS's country and RPKI status in every answer ([`d1b5ce7`](https://github.com/vpndetection-io/sdk-perl/commit/d1b5ce722d72df2dcbbb6e785dd75a472160a56e))

## 3.17.0 - 2026-11-20

### Features

- Re-pin the spec to 2026.11.20: the network, service, company and abuse members ([`d23986e`](https://github.com/vpndetection-io/sdk-perl/commit/d23986ef048f463e8e4f770f7ff9f9ec4f47192e))
- Read the network, service, company and abuse members of an answer ([`8f5349b`](https://github.com/vpndetection-io/sdk-perl/commit/8f5349b91dfd5a7e9a05e50eddf62c9ca35fa6aa))

### Fixes

- Cache a spent trial's or a reached cap's answer for a minute at most ([`3616cfd`](https://github.com/vpndetection-io/sdk-perl/commit/3616cfd6dadfcc8fb7cba78585ce7e0a693a6a02))
- Describe the free plan's trial without a count or a period ([`6442a10`](https://github.com/vpndetection-io/sdk-perl/commit/6442a10b4f3aa6e5ab702dafccf2e52804143480))

## 3.16.1 - 2026-11-19

### Fixes

- Re-pin the spec to 2026.11.18: a key over plain HTTP is refused ([`ef736d3`](https://github.com/vpndetection-io/sdk-perl/commit/ef736d33cf789ce0b27dd52c0ef52aca2e8b8793))

## 3.16.0 - 2026-11-18

### Features

- Read cap_reached past a paid plan's overage cap, and re-pin the spec ([`ca0cffb`](https://github.com/vpndetection-io/sdk-perl/commit/ca0cffb8957cab256fa090d1a328b71529152cdc))

## 3.15.0 - 2026-11-16

### Features

- Read the plan's name, required beside its key ([`671bb1f`](https://github.com/vpndetection-io/sdk-perl/commit/671bb1f075d8dc75a71f1e015939f4d79073194e))

### Fixes

- Leave a .git file out of the distribution, as a .git directory is ([`369b7da`](https://github.com/vpndetection-io/sdk-perl/commit/369b7da7e53599a07ddc52fbba86b045760785a4))

## 3.14.0 - 2026-11-14

### Features

- Re-pin the spec to 2026.11.14: is_bogon on every answer, and provider_name beside each provider ([`3d970a5`](https://github.com/vpndetection-io/sdk-perl/commit/3d970a57d4af0655e8a793f94c8c245c1a6e1f61))

## 3.13.2 - 2026-11-13

### Fixes

- Read a served null flag or trial_expired as undef, never 0 ([`0c2100d`](https://github.com/vpndetection-io/sdk-perl/commit/0c2100da57e7daaefbdec5623c1dcf627c4dcefc))
- Re-pin the spec to 2026.11.12: plainer words on the 401 and the batch rate limit ([`2eefa6e`](https://github.com/vpndetection-io/sdk-perl/commit/2eefa6e21398eafec1aaebf0c6d5ff053d66065b))
- Say that a batch request of one address is answered as its lookup ([`2e99c67`](https://github.com/vpndetection-io/sdk-perl/commit/2e99c67135a9d8d78ffe9bac9f8a91c65877aceb))

## 3.13.1 - 2026-11-11

### Fixes

- Say the free plan's daily trial and Unlimited, the free plan, and re-pin the spec ([`913a201`](https://github.com/vpndetection-io/sdk-perl/commit/913a2015f7f113217906aa8b0ef01b6e78589a80))

## 3.13.0 - 2026-11-11

### Features

- Add trial_expired for a trial key's answers, and re-pin the spec ([`726bf3e`](https://github.com/vpndetection-io/sdk-perl/commit/726bf3e86903a48bfab49c4afeaa6f30ffa335c5))

## 3.12.2 - 2026-11-11

### Fixes

- Name the Unlimited tier and its terms, and re-pin the spec ([`bbc1056`](https://github.com/vpndetection-io/sdk-perl/commit/bbc1056ba07626b4dbc464747356d198eb4cfe7e))

## 3.12.1 - 2026-11-11

### Fixes

- Re-pin the spec's 2026.11.11 rebuild: plainer words on lookups without a key ([`d8e0427`](https://github.com/vpndetection-io/sdk-perl/commit/d8e0427a42cd22b651b75e9d724e27e0015a17a6))

## 3.12.0 - 2026-11-11

### Features

- Re-pin the spec to 2026.11.11: a lookup without a key answers more ([`b2a1f78`](https://github.com/vpndetection-io/sdk-perl/commit/b2a1f78ae59f0b636463bf54fb7318bc5506304a))

## 3.11.1 - 2026-11-09

### Fixes

- Say how far a short transfer got under Mojolicious 9.54 too ([`9a51c6f`](https://github.com/vpndetection-io/sdk-perl/commit/9a51c6f5e0f6c1a31f7360ca4a640633596f90c6))
- Re-pin the spec to 2026.11.08: plainer endpoint descriptions ([`253acfc`](https://github.com/vpndetection-io/sdk-perl/commit/253acfc71d022152565f04054591c37da77f3aeb))

## 3.11.0 - 2026-11-07

### Features

- Download the build a database.updated webhook names ([`5cc9d6e`](https://github.com/vpndetection-io/sdk-perl/commit/5cc9d6e58cebea3c07a658c83eb3316c0554de67))

### Fixes

- Re-pin the spec to 2026.11.05: the download's build parameter ([`f7b0582`](https://github.com/vpndetection-io/sdk-perl/commit/f7b05829b93452a3f022aba1f9164cd6afe7cdae))

## 3.10.3 - 2026-11-05

### Fixes

- End a device poll once its wait runs to the deadline, NaN included ([`b0cc83c`](https://github.com/vpndetection-io/sdk-perl/commit/b0cc83c739abadc89ffca096ce6b458fbc17333d))

## 3.10.2 - 2026-11-01

### Fixes

- Refuse a bad retries or concurrency, or a key past U+00FF ([`bc73fac`](https://github.com/vpndetection-io/sdk-perl/commit/bc73fac379ce5e33ee5db5e21af708c8ffe846fb))
- Refuse a date or date-time member that is not RFC 3339 ([`3d2839f`](https://github.com/vpndetection-io/sdk-perl/commit/3d2839f97975408cce89429147dabbeff938f6ce))

## 3.10.1 - 2026-10-26

### Fixes

- Re-pin the spec to 2026.10.25: Retry-After on myip's 429 ([`b2e3199`](https://github.com/vpndetection-io/sdk-perl/commit/b2e3199a4209a2656e7e1b48072845e2ac7aad04))

## 3.10.0 - 2026-10-20

### Features

- Add location and asn to lookup results, a bogon's included ([`0b5c2b6`](https://github.com/vpndetection-io/sdk-perl/commit/0b5c2b67935a7a8a3d91ac7e97b269fb4e324366))

## 3.9.0 - 2026-10-20

### Features

- Add oauth->register, for RFC 7591 dynamic client registration ([`1248cc4`](https://github.com/vpndetection-io/sdk-perl/commit/1248cc46329a0f2afea4531e97025e8ee546de6d))

## 3.8.1 - 2026-10-20

### Fixes

- Refuse an answer, a key or a Retry-After the spec does not allow ([`c60e555`](https://github.com/vpndetection-io/sdk-perl/commit/c60e555db3b8a48bb85d25f62ad594744f410e59))
- Keep credentials off command lines, and check the tarball CPAN serves ([`782f676`](https://github.com/vpndetection-io/sdk-perl/commit/782f676ecfc367c1971dc554878a8688f5a7b23b))

## 3.8.0 - 2026-10-19

### Features

- Re-pin the spec to 2026.10.19: num_ports and num_proxies in the pubproxy detail ([`ac7ce7c`](https://github.com/vpndetection-io/sdk-perl/commit/ac7ce7cfa8596ddbc817651200538c638fb4d83e))

## 3.7.0 - 2026-10-18

### Features

- Re-pin the spec to 2026.10.18: is_pubproxy and the pubproxy detail ([`93384fc`](https://github.com/vpndetection-io/sdk-perl/commit/93384fc65950d2f8fa8afb59dff03be605a2aabe))

## 3.6.0 - 2026-10-17

### Features

- Re-pin the spec to 2026.10.16: dynamic client registration ([`9875fa0`](https://github.com/vpndetection-io/sdk-perl/commit/9875fa07b2d77d88948c4ffbd523d51abc457f02))

## 3.5.5 - 2026-10-16

### Fixes

- Re-pin the spec to 2026.10.15: descriptions in US spelling ([`a76a981`](https://github.com/vpndetection-io/sdk-perl/commit/a76a98105739a64bb1890188deffe535b01cb6e4))

## 3.5.4 - 2026-10-15

### Fixes

- Retry an unreadable answer to OAuth discovery and device authorization ([`dfde9e2`](https://github.com/vpndetection-io/sdk-perl/commit/dfde9e266170aa081367cb80d1b48ed57680cd0d))

## 3.5.3 - 2026-10-10

### Fixes

- Re-pin the spec to 2026.10.09: rotating a key needs apikeys.reveal ([`891a1d3`](https://github.com/vpndetection-io/sdk-perl/commit/891a1d3fd1cfff847194508f3c68811a6b93b2cd))

## 3.5.2 - 2026-10-06

### Fixes

- Raise a database answer missing what the call returns as server_error ([`4013055`](https://github.com/vpndetection-io/sdk-perl/commit/40130559d6313d9582149e5e12e308c3d1c6c4fb))

## 3.5.1 - 2026-10-04

### Fixes

- Re-pin the spec to 2026.10.03: metadata needs no license ([`746bb99`](https://github.com/vpndetection-io/sdk-perl/commit/746bb99aaeb4d35065959152b4698d3ea917f478))

## 3.5.0 - 2026-10-03

### Features

- Add the authorization code sign-in, with PKCE ([`8fd7644`](https://github.com/vpndetection-io/sdk-perl/commit/8fd76443a1f1b19462517e934267d5418499f314))

## 3.4.1 - 2026-09-29

### Fixes

- Judge an IPv4-mapped address as the IPv4 address it carries ([`6b3f88e`](https://github.com/vpndetection-io/sdk-perl/commit/6b3f88eb7a184d153c4be494415eb08c162ff770))
- Treat a timeout written as a string zero as no bound, as 0 is ([`553b657`](https://github.com/vpndetection-io/sdk-perl/commit/553b657218edc979a8bad180b06aaf6d70b9bb5d))
- Recognize 26 more reserved ranges as bogons, as the API does ([`9f13904`](https://github.com/vpndetection-io/sdk-perl/commit/9f139040f8274b08af84931fd96338ecdcaa644f))

## 3.4.0 - 2026-09-27

### Features

- Re-pin the spec to 2026.09.26, adding client_id_metadata_document_supported ([`a5ad6c1`](https://github.com/vpndetection-io/sdk-perl/commit/a5ad6c12635dbecff6e45cc58df384fbfc411d70))

## 3.3.3 - 2026-09-26

### Fixes

- Share one request per address between concurrent misses ([`88773d9`](https://github.com/vpndetection-io/sdk-perl/commit/88773d911eb347899cc2c262acb1f2d10497c89a))

## 3.3.2 - 2026-09-23

### Fixes

- Back off between retries, and end the poll's sleep at its deadline ([`f54f147`](https://github.com/vpndetection-io/sdk-perl/commit/f54f147bfd1abef3c3eb812c56b9500d6eb246dd))
