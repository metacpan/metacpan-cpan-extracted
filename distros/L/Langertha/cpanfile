
requires 'perl', '5.024';
requires 'Carp', '1.50';   # first release that guards the @DB::args copy in caller_info (RT 131046)
requires 'Compress::Raw::Bzip2';
requires 'Compress::Raw::Zlib';
requires 'File::ShareDir::ProjectDistDir';
requires 'Future';
requires 'Future::AsyncAwait', '0.66';
requires 'HTTP::Date';
requires 'HTTP::Message';
requires 'Import::Into';
requires 'IO::Socket::SSL';   # used directly by HTTP::UserAgent (connect_address TLS checks)
requires 'JSON::MaybeXS', '1.004000';   # first release with JSON::MaybeXS::true / false
# Not used directly. OpenAPI::Modern 0.089 itself requires 0.616 (JSON::Schema::Modern::Document);
# this floor of 0.617 came with bd935f5 without a recorded reason, so it stays until one is shown
# to be unneeded.
requires 'JSON::Schema::Modern', '0.617';
requires 'Log::Any';
requires 'LWP::Protocol::https';
requires 'LWP::UserAgent';
requires 'MIME::Base64';
requires 'Module::Pluggable';
requires 'Module::Runtime';
requires 'Moose';
requires 'MooseX::NonMoose';
requires 'Net::SSLeay';       # used directly by HTTP::UserAgent (get_verify_result on the pinned session)
requires 'OpenAPI::Modern', '0.089';  # needs v0.089+ for updated evaluator handling
requires 'Path::Tiny';
requires 'Time::HiRes';
requires 'Time::Moment';
requires 'URI';
requires 'YAML::PP';   # boolean => 'JSON::PP' loads JSON::PP: core since perl 5.14, and a JSON::MaybeXS prereq

# The async _f transport is optional: without these Langertha falls back to a
# synchronous LWP client (Langertha::Role::AsyncHTTP -> Langertha::Request::SyncHTTP),
# so the _f methods keep working sequentially. Install them (or `cpanm
# --with-recommends`) for real async concurrency. See ADR 0027.
recommends 'IO::Async';
recommends 'IO::Async::SSL';
recommends 'Net::Async::HTTP';

on test => sub {
  # t/45_sync_http_real_lwp.t runs a real LWP (and Net::Async::HTTP, when
  # installed) against a local forked daemon.
  requires 'HTTP::Daemon';
  requires 'Test2::Suite';

  # t/93_to_json.t compares every JSON::MaybeXS backend; JSON::XS is the one
  # that is not pulled in transitively, so it is wanted but not required.
  recommends 'JSON::XS';
  # Only t/82_live_embedding.t loads it, behind the live gate, and skips without it.
  recommends 'Math::Vector::Similarity';
};

# The author-only critic test comes from [Test::Perl::Critic] in dist.ini, which
# registers Test::Perl::Critic itself as a develop prereq.
on develop => sub {
  requires 'Perl::Critic', '1.156';
};
