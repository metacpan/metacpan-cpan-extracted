requires 'Affix',                 'v1.4.3';
requires 'Alien::Xrepo::Runtime', 'v1.0.10';
requires 'File::ShareDir',        '1.00';
requires 'perl',                  'v5.40.0';
recommends 'Acme::Parataxis';
on configure => sub {
    requires 'Alien::Xrepo::MB',      'v1.0.10';
    requires 'Alien::Xrepo::Runtime', 'v1.0.10';
    requires 'CPAN::Meta';
    requires 'ExtUtils::Install';
    requires 'ExtUtils::InstallPaths', '0.002';
    requires 'File::ShareDir',         '1.00';
    requires 'JSON::PP',               '2';
    requires 'Module::Build';
    requires 'Path::Tiny', '0.144';
};
on build => sub {
    requires 'Affix', 'v1.4.3';
};
on test => sub {
    requires 'File::Temp';
    requires 'Test2::V0';
};
on develop => sub {
    requires 'Test::CPAN::Meta';
    requires 'Test::Pod', '1.41';
};
