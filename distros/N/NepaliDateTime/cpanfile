# cpanfile – dependency manifest for NepaliDateTime
# Install all dependencies:   cpanm --installdeps .
# Run tests after install:    prove -Ilib -r t/

requires 'perl', '5.30.0';
requires 'Carp';          # core
requires 'POSIX';         # core
requires 'Scalar::Util';  # core – strict numeric validation
requires 'Time::HiRes';   # core – now()/utcnow() microseconds

on 'configure' => sub {
    requires 'ExtUtils::MakeMaker', '6.64';
};

on 'test' => sub {
    requires 'Test2::V1', '1.302218';
    requires 'FindBin';       # core
    requires 'Pod::Checker';  # core
};

on 'develop' => sub {
    requires 'Pod::Coverage::TrustPod';
    requires 'Pod::Markdown',       '3.000';
    requires 'Test::Pod',           '1.22';
    requires 'Test::Pod::Coverage', '1.08';
};
