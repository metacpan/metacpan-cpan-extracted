requires 'perl', 'v5.26';

requires 'JSON';
requires 'Command::Run', '1.06';
requires 'List::Util', '1.56';
requires 'Hash::Util';
requires 'Clipboard';
requires 'File::Share';
requires 'App::Greple', '10.06';
requires 'App::Greple::msdoc', '1.07';
requires 'App::Greple::stripe', '1.02';
requires 'Getopt::EX::termcolor', '1.10';
requires 'App::optex::textconv', '1.08';
requires 'Text::ANSI::Fold', '2.46';
requires 'App::dozo', '1.05';
requires 'Getopt::Long::Bash', 'v2.1.0';

on 'test' => sub {
    requires 'Test::More', '0.98';
};

on 'develop' => sub {
    recommends 'Pod::Markdown';
    recommends 'App::Greple::xp', '1.00';
    recommends 'App::Greple::subst::desumasu';
};
