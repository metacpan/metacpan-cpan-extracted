requires 'Affix';
requires 'Carp';
requires 'Data::Dump';
requires 'Xeno';
requires 'perl', 'v5.40.0';
recommends 'Parataxis';
on configure => sub {
    requires 'Dist::Build', '0.028';
    requires 'Dist::Build::Xeno';
    requires 'Xeno';
    requires 'perl', 'v5.40.0';
};
on build => sub {
    requires 'Affix', 'v1.4.3';
    requires 'Xeno',  'v0.0.1';
};
on test => sub {
    requires 'IPC::Cmd';
    requires 'TAP::Harness::Env';
    requires 'Test2::Plugin::UTF8';
    requires 'Test2::Tools::Compare';
    requires 'Test2::V0';
};
on develop => sub {
    requires 'Code::TidyAll';
    requires 'Code::TidyAll::Plugin::ClangFormat';
    requires 'Code::TidyAll::Plugin::JSON';
    requires 'Code::TidyAll::Plugin::PodChecker';
    requires 'Code::TidyAll::Plugin::PodSpell';
    requires 'Code::TidyAll::Plugin::PodTidy';
    requires 'Perl::Tidy';
    requires 'Pod::Markdown::Github';
    requires 'Pod::Tidy';
    requires 'Software::License::Artistic_2_0';
    requires 'Test::CPAN::Meta';
    requires 'Test::MinimumVersion::Fast', '0.04';
    requires 'Test::PAUSE::Permissions',   '0.07';
    requires 'Test::Pod',                  '1.41';
    requires 'Test::Spellunker',           'v0.2.7';
    requires 'Version::Next';
    recommends 'App::mii', 'v1.0.0';
    recommends 'CPAN::Uploader';
};
