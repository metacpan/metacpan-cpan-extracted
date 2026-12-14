# Contributing to Google::RestApi

Bug reports and pull requests are welcome at
<https://github.com/mvsjes2/p5-google-restapi>. For security issues, see
[SECURITY.md](SECURITY.md) instead.

## Running the tests

The unit tests run offline. Each test class under `t/unit/` has a
`.pm.exchanges` file next to it holding recorded Google API requests and
responses, which are played back in place of the network.

```sh
perl Makefile.PL && make
prove -l t/

# a single test class, or a single method:
TEST_CLASS='Test::Google::RestApi::SheetsApi4::Range::Col' prove -v t/run_unit_tests.t
TEST_CLASS='Test::Google::RestApi::SheetsApi4::Range::Col' TEST_METHOD=range prove -v t/run_unit_tests.t
```

The author tests (Perl::Critic, POD, Changes) are skipped unless you set
`AUTHOR_TESTING=1`.

## Adding or changing tests that call Google

New API calls need their exchanges recorded against a live Google account
first. **Use a dedicated test account, not your own**: the tests create
and delete spreadsheets, calendars, documents and so on.

1. Create a config file for the test account and a token with
   `bin/google_restapi_oauth_token_creator`. List the scopes the tests
   need under `auth: scope:` in the config (drive, spreadsheets,
   calendar, documents, gmail.modify and tasks), or the token only gets
   profile access.
2. Check the token's scopes and that each API is enabled in the Google
   Cloud Console:

   ```sh
   GOOGLE_RESTAPI_CONFIG=~/path/to/test.yaml TEST_CLASS='Test::Google::RestApi::ScopeCheck' prove -v t/run_unit_tests.t
   ```

3. Record the exchanges for the class you changed:

   ```sh
   GOOGLE_RESTAPI_CONFIG=~/path/to/test.yaml GOOGLE_RESTAPI_LOGGER=t/etc/log4perl.conf \
     TEST_CLASS='Test::Google::RestApi::SheetsApi4::Worksheet' prove -v t/run_unit_tests.t
   ```

   Set `throttle: 1` in the config when recording many classes, to stay
   under Google's rate limits.

4. Run the whole suite offline again and include the updated
   `.pm.exchanges` files in your pull request. Check that they contain no
   tokens or personal data.

If you can't record exchanges yourself, open the pull request anyway and
say so.

## Code style

Follow the style of the surrounding code: two-space indents, argument
checking with `Type::Params` signatures, and POD for every public method.
`t/perlcritic.t` (with `AUTHOR_TESTING=1`) uses `t/etc/perlcriticrc`.
