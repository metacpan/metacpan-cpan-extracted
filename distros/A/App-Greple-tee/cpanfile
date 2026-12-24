requires 'perl', 'v5.26';

requires 'App::Greple', '10.06';
requires 'App::Greple::L', '1.01';
requires 'App::ansifold', '1.43';
requires 'Command::Run', '1.06';
requires 'Getopt::EX', '4.00';
requires 'Getopt::EX::Config', '1.03';
requires 'Unicode::EastAsianWidth';

suggests 'App::ansicolumn', '2.00';
suggests 'App::cat::v', '1.07';

on 'test' => sub {
    requires 'Test::More', '0.98';
    requires 'Data::Section::Simple';
    requires 'File::Spec';
    requires 'File::Slurper';
};

on 'develop' => sub {
    recommends 'App::Greple::xlate', '0.38';
    recommends 'App::Greple::subst::desumasu';
};

