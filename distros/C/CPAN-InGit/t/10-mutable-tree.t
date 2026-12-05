use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use File::Temp;
use Archive::Tar;
use IO::Compress::Gzip qw( gzip $GzipError );
use IO::Compress::Bzip2 qw( bzip2 $Bzip2Error );
use IO::Compress::Zip qw( $ZipError );
use CPAN::InGit;
use CPAN::InGit::MutableTree;
use Git::Raw;
use v5.36;

my $have_git= `git --version`;
note "git command ".($have_git // 'unavailable');

subtest in_bare_repo => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $git_repo= Git::Raw::Repository->init($repodir, 1); # new bare repo in tmpdir
   note "repo at $repodir";

   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   
   # get_path on an empty tree returns undef (doesn't die)
   is( $mtree->get_path("example/test.txt"), undef, 'nonexistent test.txt' );
   is( $mtree->has_changes, F, 'has_changes = false' );
   # set_path should succeed, and then get_path should return an "entry" [ $blob, $mode ]
   ok( $mtree->set_path("example/test.txt", \"Hello"), 'set_path test.txt' );
   is( $mtree->has_changes, T, 'has_chagnes = true' );
   is( $mtree->get_path("example/test.txt"),
       [ object { call is_blob => T; }, number_gt 0 ],
       'get_path test.txt' );
   #  build the tree to be committed
   ok( $mtree->update_tree(), 'update_tree' );
   is( $mtree->tree, object { call is_tree => T; }, 'tree attribute updated' );
   # Make first commit of a new branch
   is( $mtree->commit("Initial commit", create_branch => 'www_cpan_org'),
       object { call message => 'Initial commit'; },
       'commit' );
   is( $mtree->branch,
       object {
          call is_head => F;
          call name => 'refs/heads/www_cpan_org';
       },
       'new branch' );
   # Later commits extend the branch, each from the previous one
   my @commits;
   for my $n (2, 3) {
      $mtree->set_path("example/test.txt", \"Hello $n");
      push @commits, $mtree->commit("Commit $n");
   }
   is( [ $commits[1]->parents ], [ object { call id => $commits[0]->id; } ], 'third commit follows the second' );
   is( $mtree->branch->target->id, $commits[1]->id, 'branch attribute is current' );
};

subtest in_workdir => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $git_repo= Git::Raw::Repository->init($repodir, 0); # new repo with workdir
   note "repo at $repodir";

   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo, use_workdir => 1);
   
   # get_path on an empty tree returns undef (doesn't die)
   is( $mtree->get_path("example/test.txt"), undef, 'nonexistent test.txt' );
   is( $mtree->has_changes, F, 'has_changes = false' );
   # set_path should succeed, and then get_path should return an "entry" [ $blob, $mode ]
   ok( $mtree->set_path("example/test.txt", \"Hello"), 'set_path test.txt' );
   is( $mtree->has_changes, T, 'has_chagnes = true' );
   is( $mtree->get_path("example/test.txt"),
       [ object { call is_blob => T; }, number_gt 0 ],
       'get_path test.txt' );
   # the path should also exist in the filesystem now
   is( -s "$repodir/example/test.txt", 5, 'disk file created to match' );
   is( Git::Raw::Repository->open("$repodir")->index->find('example/test.txt'),
       object { call blob => object { call content => 'Hello'; }; },
       'addition persisted to the index before committing' );
   
   #  build the tree to be committed
   ok( $mtree->update_tree(), 'update_tree' );
   is( $mtree->tree, object { call is_tree => T; }, 'tree attribute updated' );
   # Make first commit of a new branch
   is( $mtree->commit("Initial commit", create_branch => 'www_cpan_org'),
       object { call message => 'Initial commit'; },
       'commit' );
   is( $mtree->branch, object { call is_head => T; call name => 'refs/heads/www_cpan_org'; }, 'new branch' );
   is( slurp("$repodir/.git/HEAD"), "ref: refs/heads/www_cpan_org\n", 'HEAD pointed at branch' );
   # Git command should report no changes and that HEAD points at the branch
   if ($have_git) {
      local $ENV{GIT_WORK_TREE}= $repodir;
      local $ENV{GIT_DIR}= "$repodir/.git";
      is( scalar `git status -sb`, "## www_cpan_org\n", 'on branch www_cpan_org, no changes in workdir' );
   }

   my $head_id= $git_repo->head->target->id;
   # Preserve changes the user already staged while adding, modifying, and removing files.
   mkfile("$repodir/unrelated.txt", 'Already staged');
   $git_repo->index->add('unrelated.txt');
   $git_repo->index->write;
   $mtree->set_path('example/test.txt', \'Updated');
   is( slurp("$repodir/example/test.txt"), 'Updated', 'working file updated' );
   is( Git::Raw::Repository->open("$repodir")->index->find('example/test.txt'),
       object { call blob => object { call content => 'Updated'; }; },
       'modification persisted to the index before committing' );
   $mtree->set_path('example/another.txt', \'Another');
   $mtree->set_path('example/test.txt', undef);
   ok( !-e "$repodir/example/test.txt", 'working file removed' );
   my $reopened= Git::Raw::Repository->open("$repodir");
   is( $reopened->index->find('example/test.txt'), undef, 'removal persisted to the index' );
   is( $reopened->index->find('example/another.txt'),
       object { call blob => object { call content => 'Another'; }; },
       'another addition persisted to the index' );
   is( $reopened->index->find('unrelated.txt'),
       object { call blob => object { call content => 'Already staged'; }; },
       'unrelated staged change preserved' );
   is( $reopened->head->target->id, $head_id, 'staging leaves the branch commit unchanged' );
   if ($have_git) {
      local $ENV{GIT_WORK_TREE}= $repodir;
      local $ENV{GIT_DIR}= "$repodir/.git";
      is( scalar `git status --porcelain`,
          "A  example/another.txt\nD  example/test.txt\nA  unrelated.txt\n",
          'git sees additions and deletion staged for the user to commit' );
   }
};

subtest directories => sub {
   for my $use_workdir (0, 1) {
      my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
      my $git_repo= Git::Raw::Repository->init($repodir, !$use_workdir);
      my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
      my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo, use_workdir => $use_workdir);
      my $label= $use_workdir? 'workdir' : 'bare';

      is( $mtree->list_dir, undef, "$label: no root directory in an empty tree" ) unless $use_workdir;
      $mtree->set_path('top.txt', \'top');
      $mtree->set_path('dir', {
         'a.txt'       => \'A',
         'bin/run'     => [ \'#!/bin/sh', 0100755 ],
         'sub'         => { 'b.txt' => \'B', 'link' => [ \'b.txt', 0120000 ] },
      });
      is( $mtree->list_dir('dir'),
         { 'a.txt' => [ object { call content => 'A' }, 0100644 ],
           'bin'   => [ object { call is_tree => T }, 0040000 ],
           'sub'   => [ object { call is_tree => T }, 0040000 ] },
         "$label: list_dir of pending directory" );
      is( $mtree->get_path('dir/bin/run'), [ object { call content => '#!/bin/sh' }, 0100755 ], "$label: executable" );
      is( $mtree->get_path('dir/sub/link'), [ object { call content => 'b.txt' }, 0120000 ], "$label: symlink" );
      is( [ sort keys %{ $mtree->list_dir } ], [ 'dir', 'top.txt' ], "$label: list_dir of root" );
      is( $mtree->list_dir('top.txt'), undef, "$label: list_dir of a file" );
      is( $mtree->list_dir('nope'), undef, "$label: list_dir of a missing path" );
      if ($use_workdir) {
         is( slurp("$repodir/dir/sub/b.txt"), 'B', 'workdir: file written' );
         is( readlink("$repodir/dir/sub/link"), 'b.txt', 'workdir: symlink written' );
         ok( -x "$repodir/dir/bin/run", 'workdir: executable bit' );
      }
      $mtree->commit('first', create_branch => 'main');

      # Setting a directory replaces everything that was there
      my $before= $mtree->get_path('dir')->[0];
      $mtree->set_path('dir', { 'a.txt' => \'A2', 'new/c.txt' => \'C' });
      is( [ sort keys %{ $mtree->list_dir('dir') } ], [ 'a.txt', 'new' ], "$label: directory replaced" );
      is( $mtree->get_path('dir/sub/b.txt'), undef, "$label: old file is gone" );
      is( $mtree->get_path('dir/sub'), undef, "$label: old subdirectory is gone" );
      is( $mtree->get_path('dir/new/c.txt'), [ object { call content => 'C' }, 0100644 ], "$label: new file" );
      ok( !-e "$repodir/dir/sub", 'workdir: old subdirectory removed' ) if $use_workdir;
      # and can then be modified further
      $mtree->set_path('dir/new/d.txt', \'D');
      is( [ sort keys %{ $mtree->list_dir('dir/new') } ], [ 'c.txt', 'd.txt' ], "$label: added to new directory" );

      # compare the pending state to the previous directory
      is( $mtree->diff($mtree->tree, paths => ['top.txt']), [], "$label: no difference in top.txt" );
      my $deltas= CPAN::InGit::MutableTree->new(parent => $cpan_repo, tree => $before)
         ->diff($mtree->get_path('dir')->[0], patch => 1);
      is( $deltas,
         [
            { path => 'a.txt', status => 'modified', binary => 0, additions => 1, deletions => 1,
              old_id => T, new_id => T, old_mode => 0100644, new_mode => 0100644,
              patch => match qr/^-A\n.*^\+A2\n/ms },
            { path => 'bin/run', status => 'deleted', binary => 0, additions => 0, deletions => 1,
              old_id => T, new_id => undef, old_mode => 0100755, new_mode => undef, patch => T },
            { path => 'new/c.txt', status => 'added', binary => 0, additions => 1, deletions => 0,
              old_id => undef, new_id => T, old_mode => undef, new_mode => 0100644, patch => T },
            { path => 'new/d.txt', status => 'added', binary => 0, additions => 1, deletions => 0,
              old_id => undef, new_id => T, old_mode => undef, new_mode => 0100644, patch => T },
            { path => 'sub/b.txt', status => 'deleted', binary => 0, additions => 0, deletions => 1,
              old_id => T, new_id => undef, old_mode => 0100644, new_mode => undef, patch => T },
            { path => 'sub/link', status => 'deleted', binary => 0, additions => 0, deletions => 1,
              old_id => T, new_id => undef, old_mode => 0120000, new_mode => undef, patch => T },
         ],
         "$label: diff" );
      is( scalar @{ $mtree->diff(undef) }, 4, "$label: diff with an empty tree" );

      # A Git tree can be used as a directory, and then modified
      $mtree->set_path('copy', $before);
      is( $mtree->get_path('copy/sub/b.txt'), [ object { call content => 'B' }, 0100644 ], "$label: path within a tree" );
      $mtree->set_path('copy/sub/b.txt', undef);
      is( [ sort keys %{ $mtree->list_dir('copy/sub') } ], [ 'link' ], "$label: removed a file of the tree" );
      $mtree->set_path('copy', undef);
      is( $mtree->get_path('copy'), undef, "$label: removed directory" );
      $mtree->commit('second');
      is( [ sort keys %{ $mtree->list_dir('dir/new') } ], [ 'c.txt', 'd.txt' ], "$label: after commit" );
      is( $mtree->get_path('dir/sub'), undef, "$label: replaced directory stays gone after commit" );

      like( dies { $mtree->set_path('x', { 'a' => \'1', 'a/b' => \'2' }) }, qr/Conflicting/, "$label: conflicting entries" );
      like( dies { $mtree->set_path('x', { '../a' => \'1' }) }, qr/Invalid path/, "$label: path escaping the directory" );
   }
};

subtest unsafe_paths => sub {
   my $base= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $repodir= "$base/repo";
   mkdir $repodir or die "mkdir($repodir): $!";
   my $git_repo= Git::Raw::Repository->init($repodir, 0); # new repo with workdir
   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $config= slurp("$repodir/.git/config");

   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo, use_workdir => 1);
   for my $path ('authors/id/../../../escaped.txt', '.git/config', '.GIT./config', 'git~1/config',
      'authors/./id/x.txt', 'a\\b', "a\nb"
   ) {
      like( dies { $mtree->set_path($path, \"bytes from somewhere else\n") }, qr/Unsafe path/,
         'workdir: refuse '.escape_nonprintable($path) );
   }
   ok( !-e "$base/escaped.txt", 'workdir: nothing written outside the working tree' );
   is( slurp("$repodir/.git/config"), $config, 'workdir: .git/config unchanged' );

   $mtree->set_path('dir/old.txt', \"old\n");
   like( dies { $mtree->set_path('dir', { 'a.txt' => \"new\n", 'b/.git/config' => \"planted\n" }) },
      qr/Invalid path/, 'workdir: refuse a directory hashref containing a .git directory' );
   ok( -e "$repodir/dir/old.txt" && !-e "$repodir/dir/a.txt" && !-e "$repodir/dir/b/.git/config",
      'workdir: directory left as it was' );
   ok( $mtree->set_path('/x//y/', \"y"), 'workdir: repeated slashes are collapsed' );
   ok( -f "$repodir/x/y", 'workdir: collapsed path written' );
   like( dies { $mtree->check_new_paths('authors/id/../x') }, qr/Unsafe path/, 'check_new_paths refuses ..' );

   my $bare= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   like( dies { $bare->set_path('a/../b', \"x") }, qr/Unsafe path/, 'bare: refuse ..' );
   ok( !$bare->has_changes, 'bare: no pending change recorded' );
};

subtest workdir_symlinks => sub {
   my $base= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my ($repodir, $outside)= ("$base/repo", "$base/outside");
   mkdir $_ or die "mkdir($_): $!" for $repodir, $outside, "$outside/empty";
   my $git_repo= Git::Raw::Repository->init($repodir, 0); # new repo with workdir
   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $mtree= CPAN::InGit::MutableTree->new(parent => $cpan_repo, use_workdir => 1);

   # Symlink targets must stay within the repository
   for ([ 'abs' => $outside ], [ 'up' => '../outside' ], [ 'd/up2' => '../../outside' ],
        [ 'git' => '.git/config' ], [ 'd/git' => '../.git' ], [ 'empty' => '' ]
   ) {
      my ($path, $target)= @$_;
      like( dies { $mtree->set_path($path, \$target, mode => 0120000) }, qr/Unsafe symlink/,
         "refuse symlink $path -> '$target'" );
      ok( !-l "$repodir/$path", "$path not written" );
   }
   like( dies { $mtree->set_path('d', { 'ok.txt' => \"ok\n", 'link' => [ \'../../outside', 0120000 ] }) },
      qr/Unsafe symlink/, 'refuse a directory containing an unsafe symlink' );
   ok( !-e "$repodir/d", 'nothing of the directory was written' );
   ok( $mtree->set_path('d/sub/link', \'../../top.txt', mode => 0120000), 'symlink within the repo' );
   is( readlink("$repodir/d/sub/link"), '../../top.txt', 'symlink written' );

   # Nothing is written or removed through a symlink already in the working directory,
   # whether or not it is tracked
   symlink $outside, "$repodir/planted" or die "symlink: $!";
   like( dies { $mtree->set_path('planted/f', \"x") }, qr/not a directory/, 'refuse write through untracked symlink' );
   like( dies { $mtree->set_path('planted/sub/f', \"x") }, qr/not a directory/, 'refuse mkdir through untracked symlink' );
   like( dies { $mtree->set_path('planted', { 'f' => \"x" }) }, qr/not a directory/,
      'refuse to fill a directory through an untracked symlink' );
   ok( !-e "$outside/f" && !-e "$outside/sub", 'nothing written outside' );
   ok( $mtree->set_path('planted', undef), 'removing the symlink path succeeds' );
   ok( -d "$outside/empty", 'empty directory outside was not removed' );

   # A tracked symlink (as if it had been committed some other way) is no different
   $git_repo->index->add_frombuffer('tracked', $outside, 0120000);
   symlink $outside, "$repodir/tracked" or die "symlink: $!";
   like( dies { $mtree->set_path('tracked/f', \"x") }, qr/not a directory/, 'refuse write through tracked symlink' );
   ok( !-e "$outside/f", 'nothing written outside' );
   ok( $mtree->set_path('tracked', { 'f' => \"inside\n" }), 'replace the tracked symlink with a directory' );
   ok( !-l "$repodir/tracked" && -f "$repodir/tracked/f" && !-e "$outside/f", 'directory written in place of the link' );
   ok( -d "$outside/empty", 'empty directory outside was not removed' );

   # Bare trees store symlinks as data, with no restriction
   my $bare= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   ok( $bare->set_path('abs', \$outside, mode => 0120000), 'bare: absolute symlink is just a blob' );
};

# Build an archive from a list of  [ $path, $content, $mode ], where mode 0120000 is a symlink
# whose content is the target.  $format is 'tar', 'gz', 'bz2', 'xz' or 'zip'.
sub make_archive($format, @files) {
   if ($format eq 'zip') {
      my $zip;
      my $z;
      for (@files) {
         my ($path, $content)= @$_;
         if ($z) { $z->newStream(Name => $path) } else { $z= IO::Compress::Zip->new(\$zip, Name => $path) or die $ZipError }
         $z->print($content);
      }
      $z->close;
      return $zip;
   }
   my $tar= Archive::Tar->new;
   for (@files) {
      my ($path, $content, $mode)= @$_;
      $tar->add_data($path, ($mode // 0) == 0120000
         ? ('', { type => Archive::Tar::Constant::SYMLINK, linkname => $content })
         : ($content, { mode => ($mode // 0644) & 0777 }));
   }
   my $raw= $tar->write;
   return $raw if $format eq 'tar';
   my $out;
   if ($format eq 'gz')     { gzip \$raw => \$out or die $GzipError }
   elsif ($format eq 'bz2') { bzip2 \$raw => \$out or die $Bzip2Error }
   elsif ($format eq 'xz')  { IO::Compress::Xz::xz(\$raw => \$out) or die $IO::Compress::Xz::XzError }
   return $out;
}

sub limit_error($limit) {
   object { prop blessed => 'CPAN::InGit::ArchiveLimit'; call limit => $limit; call value => T; }
}

subtest import_from_archive => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $cpan_repo= CPAN::InGit->new(repo => Git::Raw::Repository->init($repodir, 1));
   my @files= ( [ 'Dist-1/README', "readme\n" ], [ 'Dist-1/bin/run', "#!perl\n", 0100755 ],
                [ 'Dist-1/lib/Dist.pm', "package Dist;\n1;\n" ], [ 'Dist-1/latest', 'lib/Dist.pm', 0120000 ] );
   my @formats= ('tar', 'gz', 'bz2', (eval { require IO::Compress::Xz; 1 }? 'xz' : ()));
   note "IO::Compress::Xz not installed; skipping .tar.xz" unless grep $_ eq 'xz', @formats;
   # Blob objects hold their content, so pending changes are folded into trees as they grow
   {
      local $CPAN::InGit::MutableTree::update_tree_bytes= 250;
      my @many= map [ sprintf('Many-1/file%02d', $_), ('x' x 99)."$_" ], 1..20;
      my $t= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
      my $updates= 0;
      no warnings 'redefine';
      my $orig= \&CPAN::InGit::MutableTree::update_tree;
      local *CPAN::InGit::MutableTree::update_tree= sub { ++$updates; goto $orig };
      $t->import_from_archive(\make_archive('gz', @many), name => 'Many-1.tar.gz');
      is( $updates, 6, 'update_tree after every 250 bytes' );
      my $pending= 0;
      my $count; $count= sub ($n) { ref $_ eq 'HASH'? $count->($_) : ++$pending for values %$n };
      $count->($t->_changes);
      undef $count;
      ok( $pending <= 2, "few files pending ($pending)" );
      is( [ map $t->get_path($_->[0])->[0]->content, @many ], [ map $_->[1], @many ], 'every file imported' );
   }

   for my $format (@formats, 'zip') {
      my $t= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
      my @f= $format eq 'zip'? (grep !$_->[2], @files) : @files; # no modes or symlinks in zip
      ok( $t->import_from_archive(\make_archive($format, @f), path => 'dest', name => "Dist-1.$format"), "import $format" );
      is( $t->get_path('dest/Dist-1/lib/Dist.pm'), [ object { call content => "package Dist;\n1;\n" }, 0100644 ], "$format: file" );
      next if $format eq 'zip';
      is( $t->get_path('dest/Dist-1/bin/run')->[1], 0100755, "$format: executable" );
      is( $t->get_path('dest/Dist-1/latest'), [ object { call content => 'lib/Dist.pm' }, 0120000 ], "$format: symlink" );
   }

   # Limits, as options or from the globals
   my $big= "x" x 1000;
   my %archive= map +($_ => make_archive($_, [ 'a', 'a' ], [ 'b', $big ])), qw( gz zip );
   for my $format (sort keys %archive) {
      my $t= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
      is( dies { $t->import_from_archive(\$archive{$format}, max_files => 1) }, limit_error('max_files'), "$format: max_files" );
      is( dies { $t->import_from_archive(\$archive{$format}, max_file_size => 999) }, limit_error('max_file_size'), "$format: max_file_size" );
      is( dies { $t->import_from_archive(\$archive{$format}, max_total_size => 900) }, limit_error('max_total_size'), "$format: max_total_size" );
      {
         local $CPAN::InGit::MutableTree::archive_limits{max_files}= 1;
         is( dies { $t->import_from_archive(\$archive{$format}) }, limit_error('max_files'), "$format: max_files from the global" );
         ok( $t->import_from_archive(\$archive{$format}, max_files => 0), "$format: limit disabled by option" );
      }
      is( $t->get_path('b')->[0]->content, $big, "$format: imported" );
   }
   like( dies { CPAN::InGit::MutableTree->new(parent => $cpan_repo)->import_from_archive(\$archive{gz}, max_file_size => 999) },
      qr/^archive exceeds the max_file_size limit of 999$/, 'message' );
   # Zeros after the end of a tar never appear in a header, but are still counted
   my $tar= make_archive('tar', [ 'a', 'a' ]) . ("\0" x 1_000_000);
   gzip \$tar => \my $padded or die $GzipError;
   is( dies { CPAN::InGit::MutableTree->new(parent => $cpan_repo)->import_from_archive(\$padded, max_total_size => 100_000) },
      limit_error('max_total_size'), 'padding after the end of the tar is counted' );
   my $failed= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   eval { $failed->import_from_archive(\$archive{gz}, max_file_size => 999) };
   ok( !$failed->has_changes && !$failed->get_path('a'), 'a refused archive changes nothing' );

   # Collisions within the archive
   my $dup= make_archive('tar', [ 'x', 'first' ], [ 'x', 'second' ]);
   my $file_dir= make_archive('tar', [ 'a', 'file' ], [ 'a/b', 'nested' ]);
   my $t= CPAN::InGit::MutableTree->new(parent => $cpan_repo);
   like( dies { $t->import_from_archive(\$dup) }, qr/Duplicate archive path 'x'/, 'duplicate: die' );
   like( dies { $t->import_from_archive(\$file_dir) }, qr/Conflicting archive paths 'a' and 'a\/b'/, 'file and directory: die' );
   $t->import_from_archive(\$dup, path => 'one', overwrite => 1);
   $t->import_from_archive(\$dup, path => 'zero', overwrite => 0);
   is( [ map $t->get_path("$_/x")->[0]->content, qw( one zero ) ], [ 'second', 'first' ], 'duplicate: overwrite 1 and 0' );
   $t->import_from_archive(\$file_dir, path => 'one', overwrite => 1);
   $t->import_from_archive(\$file_dir, path => 'zero', overwrite => 0);
   is( $t->get_path('one/a/b')->[0]->content, 'nested', 'file and directory: overwrite 1' );
   is( $t->get_path('zero/a')->[0]->content, 'file', 'file and directory: overwrite 0' );

   # Collisions with the tree
   like( dies { $t->import_from_archive(\make_archive('tar', [ 'x', 'new' ]), path => 'one', overwrite => 'die') }, qr/'one\/x' already exists/, 'existing file: die' );
   is( $t->get_path('one/x')->[0]->content, 'second', 'tree unchanged' );
   like( dies { $t->import_from_archive(\make_archive('tar', [ 'a/b', 'nested' ]), path => 'zero') }, qr/'zero\/a' already exists/, 'existing file in the way: die' );
   $t->set_path('one/x', \'existing');
   $t->import_from_archive(\make_archive('tar', [ 'x', 'new' ], [ 'y', 'y' ]), path => 'one', overwrite => 0);
   is( [ map $t->get_path("one/$_")->[0]->content, qw( x y ) ], [ 'existing', 'y' ], 'existing file: overwrite 0' );
   $t->import_from_archive(\make_archive('tar', [ 'x/z', 'dir' ]), path => 'one', overwrite => 1);
   is( $t->get_path('one/x/z')->[0]->content, 'dir', 'existing file replaced by a directory' );
   $t->import_from_archive(\make_archive('tar', [ 'x', 'file again' ]), path => 'one', overwrite => 1);
   is( $t->get_path('one/x')->[0]->content, 'file again', 'existing directory replaced by a file' );
   like( dies { $t->import_from_archive(\$dup, overwrite => 'yes') }, qr/Invalid 'overwrite'/, 'invalid overwrite option' );
   like( dies { $t->import_from_archive(\make_archive('tar', [ 'd/../../x', 'x' ])) }, qr/Unsafe archive path/, 'unsafe path' );
};

subtest import_into_workdir => sub {
   my $repodir= File::Temp->newdir(CLEANUP => $ENV{TEST_CPAN_MIRROR_INGIT_CLEANUP} // 1);
   my $git_repo= Git::Raw::Repository->init($repodir, 0);
   my $cpan_repo= CPAN::InGit->new(repo => $git_repo);
   my $t= CPAN::InGit::MutableTree->new(parent => $cpan_repo, use_workdir => 1);
   my $archive= make_archive('gz', [ 'D-1/lib/D.pm', "package D;\n1;\n" ], [ 'D-1/bin/d', "#!perl\n", 0100755 ],
                                   [ 'D-1/link', 'lib/D.pm', 0120000 ]);
   ok( $t->import_from_archive(\$archive, path => 'imp'), 'import into the working directory' );
   is( slurp("$repodir/imp/D-1/lib/D.pm"), "package D;\n1;\n", 'file written' );
   ok( -x "$repodir/imp/D-1/bin/d", 'executable written' );
   is( readlink("$repodir/imp/D-1/link"), 'lib/D.pm', 'symlink written' );
   is( [ sort map $_->path, $git_repo->index->entries ], [ 'imp/D-1/bin/d', 'imp/D-1/lib/D.pm', 'imp/D-1/link' ],
      'files are in the index' );
   is( [ sort map $_->path, Git::Raw::Repository->open("$repodir")->index->entries ],
      [ 'imp/D-1/bin/d', 'imp/D-1/lib/D.pm', 'imp/D-1/link' ], 'index was written' );

   is( dies { $t->import_from_archive(\$archive, path => 'nope', max_files => 2) }, limit_error('max_files'), 'limit' );
   ok( !-e "$repodir/nope", 'nothing written when the archive is refused' );
   like( dies { $t->import_from_archive(\make_archive('tar', [ 'ok', 'ok' ], [ 'out', '../../etc', 0120000 ]), path => 'bad') },
      qr/Unsafe symlink/, 'symlink out of the repo' );
   ok( !-e "$repodir/bad", 'nothing written when a symlink is unsafe' );
   mkdir "$repodir/untracked";
   mkfile("$repodir/untracked/x", "mine\n");
   like( dies { $t->import_from_archive(\make_archive('tar', [ 'x', 'theirs' ]), path => 'untracked') },
      qr/'untracked\/x' already exists/, 'untracked file is a collision' );
   is( slurp("$repodir/untracked/x"), "mine\n", 'untracked file unchanged' );
};

done_testing;
