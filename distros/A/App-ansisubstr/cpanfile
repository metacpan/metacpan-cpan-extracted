requires 'perl', '5.024';
requires 'Encode';
requires 'Getopt::EX::Hashed', '1.05';
requires 'Getopt::EX::Long';
requires 'Pod::Usage';
requires 'Term::ANSIColor::Concise', '2.08';
requires 'Text::ANSI::Fold', '2.40';
requires 'Text::VisualWidth::PP';

on configure => sub {
    requires 'Module::Build::Tiny', '0.035';
};

on test => sub {
    requires 'Test::More', '0.98';
    requires 'Text::ParseWords';
};
