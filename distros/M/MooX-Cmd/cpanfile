requires 'perl', '5.012';
requires 'Capture::Tiny';
requires 'Carp';
requires 'Exporter';
requires 'List::MoreUtils',   '0.406';
requires 'Module::Pluggable', '4.8';
requires 'Module::Runtime';
requires 'Moo',            '0.009013';
requires 'Package::Stash', '0.33';
requires 'Params::Util',   '0.37';
requires 'Scalar::Util';
requires 'Test::More';
requires 'parent';
recommends 'MooX::ConfigFromFile', '0.008';
recommends 'Text::Abbrev';

on test => sub {
    requires 'FindBin';
    # Not required: its own tests fail on some Windows machines, and that stopped
    # the install of everything depending on MooX::Cmd. t/04 and t/06 skip without it.
    recommends 'MooX::ConfigFromFile', '0.008';
    recommends 'MooX::Options',        '4.100';
    requires 'Test::More', '0.98';
    requires 'Text::Abbrev';
};

on develop => sub {
    requires 'MooX::ConfigFromFile', '0.008';
    requires 'Test::CPAN::Changes';
    requires 'Test::Kwalitee';
    requires 'Test::Perl::Critic';
    requires 'Test::PerlTidy';
    requires 'Test::Pod::Coverage';
    requires 'Test::Pod::Spelling::CommonMistakes';
    requires 'Test::Spelling';
};
