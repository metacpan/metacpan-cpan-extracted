requires 'Exporter';
requires 'XSLoader';
requires 'parent';
requires 'perl', '5.024';

on configure => sub {
    requires 'Module::Build', '0.4005';
};

on build => sub {
    requires 'ExtUtils::CBuilder';
};

on test => sub {
    requires 'Test::More', '0.98';
};
