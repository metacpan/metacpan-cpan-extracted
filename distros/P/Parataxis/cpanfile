requires 'Affix', 'v1.5.0';
requires 'File::Basename';
requires 'File::Spec';
on configure => sub {
    requires 'Dist::Build', '0.028';
    requires 'ExtUtils::Builder::Action::Command';
    requires 'ExtUtils::Builder::Util';
    requires 'File::Spec::Functions';
    requires 'perl', 'v5.40.0';
};
on build => sub {
    requires 'Test2::V1';
};
on test => sub {
    requires 'Test2::V1';
    recommends 'IO::Async';
    recommends 'IO::Socket::IP',  '0.32';
    recommends 'IO::Socket::SSL', '1.968';
    recommends 'Mojo::IOLoop';
    recommends 'Net::SSLeay', '1.49';
};
