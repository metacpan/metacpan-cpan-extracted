package Task::BeLike::GEEKRUTH;
use Modern::Perl;
our $VERSION   = '3.0000';           # VERSION
our $AUTHORITY = 'cpan:GEEKRUTH';    # AUTHORITY

# ABSTRACT: TIMTOWTDI, but this works for GeekRuthie

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Task::BeLike::GEEKRUTH - TIMTOWTDI, but this works for GeekRuthie

=head1 VERSION

version 3.0000

=head1 TASK CONTENTS

=head2 Infrastructure

=head3 L<Code::TidyAll>

=head3 L<Dist::Zilla>

=head3 L<Dist::Zilla::App::Command::cover>

=head3 L<Dist::Zilla::App::Command::critic>

=head3 L<Dist::Zilla::App::Command::dumpphases>

=head3 L<Dist::Zilla::App::Command::lsplugins>

=head3 L<Dist::Zilla::Plugin::Authority>

=head3 L<Dist::Zilla::Plugin::ChangeStats::Git>

=head3 L<Dist::Zilla::Plugin::CheckChangesHasContent>

=head3 L<Dist::Zilla::Plugin::CoalescePod>

=head3 L<Dist::Zilla::Plugin::ContributorCovenant>

=head3 L<Dist::Zilla::Plugin::ContributorsFile>

=head3 L<Dist::Zilla::Plugin::CopyrightYearFromGit>

=head3 L<Dist::Zilla::Plugin::Covenant>

=head3 L<Dist::Zilla::Plugin::CycloneDX>

=head3 L<Dist::Zilla::Plugin::Git>

=head3 L<Dist::Zilla::Plugin::Git::Contributors>

=head3 L<Dist::Zilla::Plugin::INI::Baked>

=head3 L<Dist::Zilla::Plugin::InstallGuide>

=head3 L<Dist::Zilla::Plugin::MetaData::BuiltWith>

=head3 L<Dist::Zilla::Plugin::MetaProvides::Package>

=head3 L<Dist::Zilla::Plugin::MinimumPerl>

=head3 L<Dist::Zilla::Plugin::NextVersion::Semantic>

=head3 L<Dist::Zilla::Plugin::OurPkgVersion>

=head3 L<Dist::Zilla::Plugin::Prereqs::Plugins>

=head3 L<Dist::Zilla::Plugin::PreviousVersion::Changelog>

=head3 L<Dist::Zilla::Plugin::ReadmeMarkdownFromPod>

=head3 L<Dist::Zilla::Plugin::RunExtraTests>

=head3 L<Dist::Zilla::Plugin::SchwartzRatio>

=head3 L<Dist::Zilla::Plugin::SecurityPolicy>

=head3 L<Dist::Zilla::Plugin::TaskWeaver>

=head3 L<Dist::Zilla::Plugin::TidyAll>

=head3 L<Dist::Zilla::Plugin::Git::PushInitial>

=head3 L<Dist::Zilla::PluginBundle::GEEKRUTH>

=head3 L<Dist::Zilla::PluginBundle::Codeberg>

=head3 L<Git::Repository>

=head3 L<Perl::Critic>

=head3 L<Perl::Critic::Bangs>

=head3 L<Perl::Critic::CognitiveComplexity>

=head3 L<Perl::Critic::Community>

=head3 L<Perl::Critic::StricterSubs>

=head3 L<Perl::Critic::TooMuchCode>

=head3 L<Perl::Tidy> 20260826

=head3 L<Pod::Coverage::TrustPod>

=head3 L<Software::Security::Policy>

=head2 Database Wrangling

=head3 L<DBD::Pg> 3.21.2

=head3 L<DBIx::Class>

=head3 L<DBIx::Class::Schema::Loader>

=head3 L<DBIx::Class::Schema::ResultSetNames>

=head3 L<DBIx::Class::Helpers>

=head3 L<DBIx::Class::MoreHelpers>

=head3 L<DBIx::Class::TemporalRelations>

=head3 L<DBIx::QuickORM>

=head2 Building Cool Stuff

=head3 L<Carp>

=head3 L<Cpanel::JSON::XS> 4.80

=head3 L<Dancer2> 2.2.0

=head3 L<Dancer2::Plugin::Auth::Extensible>

=head3 L<Dancer2::Plugin::Auth::Extensible::Provider::DBIxClass>

=head3 L<Dancer2::Plugin::Cache::CHI>

=head3 L<Dancer2::Plugin::DBIx::Class>

=head3 L<Dancer2::Plugin::Minify>

=head3 L<Dancer2::Plugin::REST>

=head3 L<Dancer2::Session::DBIC>

=head3 L<Dancer2::Template::Handlebars>

=head3 L<JSON::MaybeXS>

=head3 L<Modern::Perl>

=head3 L<Moo>

=head3 L<Plack::Handler::Starman>

=head3 L<Template::Plugin::JSON::Escape>

=head3 L<Try::Tiny>

=head3 L<YAML::Tiny>

=head2 Testing & Debugging

=head3 L<Dist::Zilla::Plugin::Test::Compile>

=head3 L<Dist::Zilla::Plugin::Test::CVE>

=head3 L<Dist::Zilla::Plugin::Test::EOF>

=head3 L<Dist::Zilla::Plugin::Test::EOL>

=head3 L<Dist::Zilla::Plugin::Test::Fixme>

=head3 L<Dist::Zilla::Plugin::Test::Kwalitee>

=head3 L<Dist::Zilla::Plugin::Test::Kwalitee::Extra>

=head3 L<Dist::Zilla::Plugin::Test::MixedScripts>

=head3 L<Dist::Zilla::Plugin::Test::NoTabs>

=head3 L<Dist::Zilla::Plugin::Test::Perl::Critic>

=head3 L<Dist::Zilla::Plugin::Test::ReportPrereqs>

=head3 L<Dist::Zilla::Plugin::Test::TidyAll>

=head3 L<Dist::Zilla::Plugin::Test::TrailingSpace>

=head3 L<Dist::Zilla::Plugin::Test::UnusedVars>

=head3 L<Memory::Usage>

=head3 L<Test::DZil>

=head3 L<Test::PostgreSQL>

=head3 L<Test::TrailingSpace>

=head3 L<Test2::Tools::Explain>

=head3 L<Test2::Tools::JSON>

=head1 INTRODUCTION

I write Perl for a living, and fully expect to do so for the rest of my career, and well into
what passes for "retirement" for a workaholic nerd like me. This
L<Dist::Zilla::Plugin::TaskWeaver> module gathers together the things I use frequently.

=head1 INITIAL INSTALLATION

I use Debian-ish systems, mostly.  Here are the packages I install on a bare system, B<before> I L<perlbrew> a perl and try to install this Task:

  sudo apt install build-essential direnv        git        \
                   postgresql      libpq-dev     unzip      \
                   vim             perlbrew

Then, in my system perl, I install the following modules:

  cpan CPAN YAML App::cpanminus Devel::Local

Then I can L<perlbrew> or compile a perl, C<perlbrew switch> or point my environment at it, install the same modules there:

    PERL5OPT="" perlbrew switch $which_perl
    PERL5OPT="" cpan CPAN YAML App::cpanminus Devel::Local

 and then this one. And it all works, except for these, where the workaround is to C<--force> them:

=over

=item L<Dancer2::Plugin::REST>

Broken on Dancer 2.2+ because the Dumper serializer got removed from core. See the
L<issue on GitHub|https://github.com/PerlDancer/Dancer2-Plugin-REST/issues/20>.

=item L<Git::Repository>

Broken test 24-errors.t. See the L<issue on RT| https://rt.cpan.org/Ticket/Display.html?id=183843>.

=item L<Test::Kwalitee::Extra>

More broken tests.  See the L<issue on RT|https://rt.cpan.org/Ticket/Display.html?id=128602>.

=back

Then there's L<Session::Token>.  It's broken on newer OSes that are using GCC 14 and up. See
the L<issue on GitHub|https://github.com/hoytech/Session-Token/issues/5>.  The workaround
for this one is trickier, since it's an XS module:

   PERL_MM_OPT="CCFLAGS='$(perl -MConfig -e 'print $Config{ccflags}') -std=gnu17'" \
    cpanm Session::Token

So, after your first run of this Task fails, step through these workarounds, and then try again.

=head1 TASK CONTENTS

=head1 AUTHOR

D Ruth Holloway <cpan@hiruthie.me>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by D Ruth Holloway.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
