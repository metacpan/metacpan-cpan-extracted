requires 'perl', '5.036';
requires 'Carp';
requires 'Data::Dumper';
requires 'Exporter';
requires 'JSON::MaybeXS';
requires 'Ref::Util';
requires 'Scalar::Util';
requires 'Sub::Util';

# from_csv and to_csv read and write with it, loading it only when
# they're called (roadmap 2026-0049); required since 2026-0068.
requires 'Text::CSV';
requires 'experimental';
requires 'namespace::clean';

# dump_to redacts secrets with it when it's installed (roadmap 2026-0038).
# A v2.0.0 changes what redact takes or returns, so dump_to takes v1.x.
recommends 'Text::Redact::Secrets', '>= v1.0.0, < v2.0.0';

on test => sub {
    requires 'Test2::V0';
    requires 'Test2::Plugin::NoWarnings';
};

on develop => sub {
    requires 'CPAN::Uploader';
    requires 'Data::Dump';
    requires 'Devel::Cover';
    requires 'Devel::NYTProf';
    requires 'JSON::PP', '4.18';
    requires 'Minilla';
    requires 'Perl::Critic';
    requires 'Perl::Tidy';
    requires 'Pod::Coverage';
    requires 'Pod::Markdown::Github';
    requires 'Software::License';
    requires 'Test2::Harness';
    requires 'Test2::Plugin::Cover';
    requires 'Test::Spellunker';
    requires 'UUID';
    requires 'Version::Next';
};
