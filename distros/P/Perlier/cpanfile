requires 'perl', '5.026';
requires 'IPC::Run3';
requires 'version', '0.9909';

on configure => sub {
  requires 'Module::Build', '0.4005';
};

on test => sub {
  requires 'JSON::PP';
  requires 'Test2::V0';
};

on develop => sub {
  requires 'Minilla', 'v3.1.0';
  requires 'Version::Next';
  requires 'CPAN::Uploader';
  # xt/readme.pl --check compares with what this version prints
  requires 'Perl::Tidy', '== 20260826';
};
