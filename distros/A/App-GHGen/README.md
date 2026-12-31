## Name

App::GHGen - GitHub Actions workflow generator, analyzer, and optimizer

## Version

Version 0.15

## Synopsis

```
# Generate workflows
ghgen generate --auto                   # Auto-detect project type
ghgen generate --type=perl              # Generate Perl workflow
ghgen generate --type=perl --customize  # Interactive customization
ghgen generate --interactive            # Choose type interactively
ghgen generate --type=perl --os=linux,macos        # Skip Windows jobs
ghgen generate --type=node --versions=20,22        # Choose versions tested
ghgen generate --type=perl --timeout=45            # Job timeout in minutes

# Analyze workflows
ghgen analyze                           # Analyze for issues
ghgen analyze --fix                     # Auto-fix issues
ghgen analyze --estimate                # Show cost estimates

# List available types
ghgen generate --list
```

## Description

GHGen Workflow Analyzer is the all-in-one solution for keeping your GitHub Actions fast,
secure, and effortlessly up-to-date.
It automatically scans your workflows for performance bottlenecks,
outdated actions,
missing security permissions, and wasted CI minutes-then applies safe, intelligent fixes or opens a clean pull request with improvements.
Whether you maintain a single project or dozens,
GHGen saves time, reduces CI costs, and enforces modern best practices without manual effort.
Developers choose it because it turns workflow maintenance from a chore into a fully automated,
reliable part of their development pipeline.

### Key Features

- **Auto-detect project type** - Intelligently scans your repository to detect language and dependencies
- **Generate optimized workflows** - Creates workflows with caching, security, concurrency, and best practices built-in
- **Analyze existing workflows** - Comprehensive analysis for performance, security, cost, and maintenance issues
- **Auto-fix issues** - Automatically applies fixes for detected problems (adds caching, updates versions, adds permissions, etc.)
- **Interactive customization** - Guided workflow creation with smart defaults and multi-select options
- **Cost estimation** - Estimates current CI minutes usage and calculates potential savings from optimizations
- **GitHub Action integration** - Run as a GitHub Action to analyze PRs, comment with suggestions, and create fix PRs
- **Per-workflow breakdown** - Detailed analysis of each workflow's cost and optimization potential

## Installation

### From CPAN

```
cpanm App::GHGen
```

### From Source

```
git clone https://github.com/nigelhorne/App-GHGen.git
cd ghgen
cpanm --installdeps .
perl Makefile.PL
make
make test
make install
```

### Quick Install Script

```
curl -L https://cpanmin.us | perl - App::GHGen
```

## Quick Start

The fastest way to get started:

```perl
# Navigate to your project
cd my-project/

# Auto-detect and generate workflow
ghgen generate --auto

# Review the generated workflow
cat .github/workflows/*-ci.yml

# Commit and push
git add .github/workflows/
git commit -m "Add CI workflow"
git push
```

That's it! GHGen will detect your project type and create an optimized workflow.

## Workflow Generation

### Auto-Detection

GHGen can automatically detect your project type by scanning for indicator files:

```
ghgen generate --auto
```

Detection looks for:

- **Perl**: cpanfile, dist.ini, Makefile.PL, Build.PL, lib/\*.pm
- **Node.js**: package.json, package-lock.json, yarn.lock
- **Python**: requirements.txt, setup.py, pyproject.toml
- **Rust**: Cargo.toml, Cargo.lock
- **Go**: go.mod, go.sum
- **Ruby**: Gemfile, Rakefile
- **Docker**: Dockerfile, docker-compose.yml

If multiple types are detected, it shows alternatives:

```
[ok] Detected project type: PERL
  Evidence: cpanfile, lib, t

Other possibilities:
  - docker (confidence: 65%)

Generate PERL workflow? [Y/n]:
```

### Specify Project Type

Generate for a specific language:

```
ghgen generate --type=perl
ghgen generate --type=node
ghgen generate --type=python
ghgen generate --type=rust
ghgen generate --type=go
ghgen generate --type=ruby
ghgen generate --type=docker
ghgen generate --type=static
```

### Choosing Operating Systems and Versions

`--os` restricts the operating systems of a Perl workflow and `--versions`
chooses the language versions tested.  Both take comma-separated lists.

```
ghgen generate --type=perl --os=linux,macos
ghgen generate --type=perl --versions=5.40,5.42
ghgen generate --type=python --versions=3.12,3.13
```

`--os` accepts `linux`, `macos` and `windows` (case-insensitive, with
`ubuntu` as an alias for `linux`) or a literal runner label such as
`ubuntu-22.04`.  The default is `linux,macos,windows`.

`--versions` replaces the version matrix.  The defaults are:

- perl 5.36, 5.38, 5.40, 5.42
- node 18.x, 20.x, 22.x
- Python 3.9, 3.10, 3.11, 3.12
- ruby 3.1, 3.2, 3.3
- java 11, 17, 21
- php 8.1, 8.2, 8.3
- go 1.22 (a single version; `--versions` turns it into a matrix)
- rust stable (a single toolchain; `--versions` turns it into a matrix)

`--versions` has no effect for `cpp`, `docker` and `static`; a warning is
printed.  A value may contain only letters, digits and `. + * - _`.

When `--os` and/or `--versions` is given for a Perl workflow, the options
are recorded as a comment on the line under the `# Created by` comment, so
the generated file shows how it was produced:

```
---
# Created by App::GHGen::PerlCustomizer
# Options: --os=linux,macos --versions=5.40,5.42
name: Perl CI
```

No comment is added when neither option is given.

### Interactive Mode

Choose from a menu of available types:

```
ghgen generate --interactive

GitHub Actions Workflow Generator
==================================================

Select a project type:

  1. Node.js/npm
  2. Python
  3. Rust
  4. Go
  5. Ruby
  6. Perl
  7. Docker
  8. Static site (GitHub Pages)

Enter number (1-8):
```

### Interactive Customization

Customize workflows with guided prompts:

```
ghgen generate --type=perl --customize
```

For Perl, you'll be asked:

- **Perl versions to test** - Select from 5.22 through 5.42 (multi-select with defaults)
- **Operating systems** - Ubuntu, macOS, Windows (multi-select)
- **Enable syntax linting** - `perl -c` check on all `.pm` files, run across every matrix cell; requires no extra CPAN modules (yes/no, default: yes)
- **Enable unused-variable check** - `warnings::unused` check, latest Perl + Ubuntu only (yes/no, default: no)
- **Enable Perl::Critic** - Code quality analysis, latest Perl + Ubuntu only (yes/no, default: yes)
- **Enable Devel::Cover** - Test coverage, latest Perl + Ubuntu only (yes/no, default: yes)
- **Branch configuration** - Which branches to run on

Example session:

```
=== Workflow Customization: PERL ===

Perl Versions to Test:
Which Perl versions?
(Enter numbers separated by commas, or 'all')
  [ok] 1. 5.40
  [ok] 2. 5.38
  [ok] 3. 5.36
    4. 5.34
    5. 5.32

Enter choices [1,2,3]: 1,2,3

Operating Systems:
Which operating systems?
  [ok] 1. ubuntu-latest
  [ok] 2. macos-latest
  [ok] 3. windows-latest

Enter choices [1,2,3]: 1,2

Code Quality Tools:
Enable syntax linting (perl -c on all matrix cells)? [Y/n]: y

Enable unused-variable check (warnings::unused, latest+ubuntu only)? [y/N]: n

Enable Perl::Critic? [Y/n]: y
Enable test coverage? [Y/n]: y
```

Each language has its own customization options appropriate to its ecosystem.

### List Available Types

See all supported project types:

```
ghgen generate --list

Available workflow templates:

  node       - Node.js/npm projects with testing and linting
  python     - Python projects with pytest and coverage
  rust       - Rust projects with cargo, clippy, and formatting
  go         - Go projects with testing and race detection
  ruby       - Ruby projects with bundler and rake
  perl       - Perl projects with cpanm, prove, and coverage
  docker     - Docker image build and push workflow
  static     - Static site deployment to GitHub Pages
```

## Workflow Analysis

### Basic Analysis

Scan all workflows in your repository for issues:

```
ghgen analyze

GitHub Actions Workflow Analyzer
==================================================

[file] Analyzing: perl-ci.yml
  [warn] No dependency caching found - increases build times
     [tip] Fix:
     - uses: actions/cache@v5
       with:
         path: ~/perl5
         key: ${{ runner.os }}-${{ matrix.perl }}-${{ hashFiles('cpanfile') }}

  [warn] Found 2 outdated action(s)
     [tip] Fix:
     Update to latest versions:
       actions/cache@v4 -> actions/cache@v5

==================================================
Summary:
  Workflows analyzed: 1
  Total issues found: 2
```

The analyzer checks for:

- **Performance Issues**
    - - Missing dependency caching (npm, pip, cargo, go, bundler, cpanm)
    - - Jobs that could run in parallel
- **Security Issues**
    - - Unpinned action versions (@master, @main)
    - - Missing permissions declarations
    - - Overly broad permissions (contents: write when read is sufficient)
- **Cost Issues**
    - - Missing concurrency controls (wasted CI on superseded runs)
    - - Overly broad triggers (runs on every push without filters)
    - - Inefficient matrix strategies
- **Maintenance Issues**
    - - Outdated action versions (v4 -> v5, v5 -> v6)
    - - Outdated runner versions (ubuntu-18.04 -> ubuntu-latest)

### Auto-Fix

Automatically apply fixes to your workflows:

```
ghgen analyze --fix

GitHub Actions Workflow Analyzer
(Auto-fix mode enabled)
==================================================

[file] Analyzing: perl-ci.yml
  [fix] Applying 3 fix(es)...
  [ok] Applied 3 fix(es)

==================================================
Summary:
  Workflows analyzed: 1
  Total issues found: 3
  Fixes applied: 3
```

Auto-fix can:

- **Add caching** - Detects project type and adds appropriate dependency caching
- **Update actions** - Updates to latest versions (cache@v4->v5, checkout@v5->v6, etc.)
- **Pin versions** - Converts @master/@main to specific version tags
- **Add permissions** - Adds `permissions: contents: read` for security
- **Add concurrency** - Adds concurrency groups to cancel superseded runs
- **Optimize triggers** - Adds branch and path filters
- **Update runners** - Changes ubuntu-18.04 to ubuntu-latest

The auto-fix feature is safe:

- Only fixes well-understood issues
- Leaves settings that are not part of an issue as they were
- Changes are easily reviewable with `git diff`
- Can be reverted if needed

**Warning:** `--fix` rewrites each file that it changes.  Comments are lost,
and keys and layout are reordered.  Commit your work first, and review the
result before committing it.

### Cost Estimation

See your current CI usage and potential savings:

```
ghgen analyze --estimate

GitHub Actions Workflow Analyzer
(Cost estimation mode)
==================================================

[stats] Estimating current CI usage...

Current Monthly Usage:
  Total CI minutes: 1,247
  Billable minutes: 0 (after 2,000 free tier)
  Estimated cost: $0.00

Per-Workflow Breakdown:
  Perl CI      840 min/month (100 runs x 8.4 min/run)
  Node.js CI   300 min/month ( 60 runs x 5.0 min/run)
  Docker       107 min/month ( 20 runs x 5.4 min/run)

[file] Analyzing: node-ci.yml
  [warn] No dependency caching found
  [warn] No concurrency group defined

==================================================
Summary:
  Workflows analyzed: 3
  Total issues found: 2

[savings] Potential Savings:
  With recommended changes: 647 CI minutes/month
  Reduction: -600 minutes (48%)
  Cost savings: $4.80/month (for private repos)

  Breakdown:
    - Adding dependency caching: ~75 min/month
    - Adding concurrency controls: ~525 min/month
```

The cost estimator considers:

- Workflow trigger frequency (push, PR, schedule)
- Estimated duration per run (based on steps and commands)
- Matrix build multipliers (e.g., 3 OS x 8 Perl versions = 24 jobs)
- Parallel vs sequential job execution
- GitHub Actions pricing ($0.008/minute for private repos, 2000 free minutes/month)

### Invalid Files

A file that is not valid YAML, or is not shaped like a workflow, is
reported and left unchanged.  The other files are still analyzed, and the
summary counts the invalid ones.

### Exit Status

`ghgen analyze` exits 1 if it finds any issue or invalid file, and 0
otherwise.  `ghgen analyze --fix` exits 0 when it runs to completion,
even if some issues or invalid files remain.

## Github Action Integration

Use GHGen as a GitHub Action to analyze workflows automatically.

### Mode 1: Comment on Pull Requests

Automatically comment on PRs that modify workflows:

```
# .github/workflows/ghgen-comment.yml
name: Analyze Workflows

on:
  pull_request:
    paths:
      - '.github/workflows/**'

permissions:
  contents: read
  pull-requests: write

jobs:
  analyze:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: nigelhorne/App-GHGen@v15
        with:
          github-token: ${{ secrets.GITHUB_TOKEN }}
          mode: comment
```

This posts a comment like:

```
## [search] GHGen Workflow Analysis

| Category | Count | Auto-fixable |
|----------|-------|--------------|
| [fast] Performance | 2 | 2 |
| [lock] Security | 1 | 1 |

### [savings] Potential Savings
- [time] Save **~650 CI minutes/month**
- [cost] Save **~$5/month** (private repos)

### [tip] How to Fix
Run locally: `ghgen analyze --fix`
```

### Mode 2: Auto-Fix With Pull Request

Automatically create PRs with fixes on a schedule:

```
# .github/workflows/ghgen-autofix.yml
name: Weekly Workflow Optimization

on:
  schedule:
    - cron: '0 9 * * 1'  # Monday 9am UTC
  workflow_dispatch:     # Manual trigger

permissions:
  contents: write
  pull-requests: write

jobs:
  optimize:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: nigelhorne/App-GHGen@v15
        with:
          github-token: ${{ secrets.GITHUB_TOKEN }}
          auto-fix: true
          create-pr: true
```

This creates a PR titled "\[bot\] Optimize GitHub Actions workflows" with all fixes applied.

### Mode 3: CI Quality Gate

Fail builds if workflow issues are found:

```
# .github/workflows/ghgen-check.yml
name: Workflow Quality Check

on:
  pull_request:
    paths:
      - '.github/workflows/**'

permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: nigelhorne/App-GHGen@v15
        id: check
      - name: Fail if issues found
        if: steps.check.outputs.issues-found > 0
        run: |
          echo "Found ${{ steps.check.outputs.issues-found }} issues"
          exit 1
```

## Supported Languages

### Perl

Comprehensive Perl testing with modern best practices.

**Features:**

- Multi-OS testing (Ubuntu, macOS, Windows)
- Multiple Perl versions (5.22 through 5.42, customizable)
- Smart minimum-version detection from cpanfile, Makefile.PL, or dist.ini
- CPAN module caching with local::lib
- **Syntax linting** with `perl -c` across every matrix cell - catches compile-time errors on every tested OS and Perl version with no extra CPAN dependencies
- Optional **unused-variable check** via [warnings::unused](https://metacpan.org/pod/warnings%3A%3Aunused) (latest Perl + Ubuntu only)
- Perl::Critic integration for code quality (latest Perl + Ubuntu only)
- Devel::Cover for test coverage (latest Perl + Ubuntu only)
- Proper environment variables (AUTOMATED\_TESTING, NO\_NETWORK\_TESTING, NONINTERACTIVE\_TESTING)
- Cross-platform compatibility (`shell: perl {0}` for linting; bash/cmd for tests)

**Example:**

```
ghgen generate --type=perl --customize
```

**Generated workflow step order:**

- 1. `actions/checkout@v6`
- 2. Setup Perl - `shogo82148/actions-setup-perl@v1.44.6`
- 3. Cache CPAN modules - `actions/cache@v5`
- 4. Install cpanm and `local::lib`
- 5. Install project dependencies
- 6. **Lint and syntax check** - all matrix cells (enabled by default)
- 7. Run tests
- 8. **Check for unused variables** - latest Perl + Ubuntu only (opt-in)
- 9. Run Perl::Critic - latest Perl + Ubuntu only (enabled by default)
- 10. Test coverage - latest Perl + Ubuntu only (enabled by default)
- 11. Show cpanm build log on failure

**Workflow-level features:**

- Security `permissions: contents: read`
- Concurrency group cancels superseded runs
- `fail-fast: false` so every matrix cell completes

### Node.js

Modern Node.js workflows with npm/yarn/pnpm support.

**Features:**

- Multiple Node.js versions (18.x, 20.x, 22.x)
- Package manager selection (npm, yarn, pnpm)
- Dependency caching (~/.npm, ~/.yarn, ~/.pnpm)
- Optional linting (ESLint)
- Optional build step
- Lock file hash-based cache keys

**Customization options:**

- Node.js versions to test
- Package manager preference
- Enable/disable linting
- Enable/disable build step

### Python

Python testing with virtual environment support.

**Features:**

- Multiple Python versions (3.9, 3.10, 3.11, 3.12, 3.13)
- pip caching (~/.cache/pip)
- flake8 linting
- pytest with coverage
- Optional black formatter checking
- requirements.txt hash-based cache

### Rust

Rust workflows with cargo, clippy, and formatting.

**Features:**

- Cargo registry and target caching
- cargo fmt formatting check
- Clippy linting with -D warnings
- Comprehensive test suite
- Optional release builds
- Cargo.lock hash-based cache

### Go

Go testing with modules and race detection.

**Features:**

- Configurable Go version
- Go modules caching (~/go/pkg/mod)
- go vet for static analysis
- Race detector (-race flag)
- Test coverage with atomic mode
- go.sum hash-based cache

### Ruby

Ruby testing with Bundler integration.

**Features:**

- Multiple Ruby versions (3.1, 3.2, 3.3)
- Automatic Bundler caching (built into setup-ruby)
- Gemfile.lock hash-based cache
- Rake integration

### Docker

Docker image building and publishing.

**Features:**

- Docker Buildx for multi-platform builds
- GitHub Container Registry (GHCR) support
- Docker Hub support
- Automatic tag extraction from git
- Layer caching with GitHub Actions cache
- Only pushes on non-PR events

### Static Sites

Static site deployment to GitHub Pages.

**Features:**

- GitHub Pages deployment
- Configurable build command
- Configurable build directory
- Artifact upload
- Proper Pages permissions
- Separate build and deploy jobs

## Configuration Detection

GHGen automatically detects configuration and adjusts workflows accordingly.

### Minimum Version Detection

For Perl, minimum version is detected from:

- cpanfile: `requires 'perl', '5.036'`
- Makefile.PL: `MIN_PERL_VERSION => '5.036'`
- dist.ini: `perl = 5.036`

Only compatible Perl versions are tested (e.g., if min is 5.36, won't test 5.32 or 5.34).

### Dependency Files

Caching is based on dependency files:

- Perl: cpanfile, dist.ini, Makefile.PL, Build.PL
- Node: package-lock.json, yarn.lock, pnpm-lock.yaml
- Python: requirements.txt, Pipfile.lock
- Rust: Cargo.lock
- Go: go.sum
- Ruby: Gemfile.lock

## Best Practices

### Workflow Generation

- **Use --auto for quick start** - Let GHGen detect your project
- **Use --customize for fine control** - Customize versions, OS, and features
- **Review before committing** - Always review generated workflows
- **Test locally first** - Use tools like `act` to test locally
- **Start with defaults** - Customize only when needed

### Workflow Analysis

- **Run analyze regularly** - Weekly `ghgen analyze` catches issues early
- **Use --estimate** - Monitor CI costs over time
- **Enable in CI** - Catch issues in PRs automatically
- **Review auto-fixes** - Always review changes before committing
- **Fix incrementally** - Don't fix everything at once if unsure

### Cost Optimization

- **Add caching** - Biggest time/cost savings
- **Add concurrency** - Cancel superseded runs
- **Filter triggers** - Only run on relevant changes
- **Optimize matrix** - Don't test unnecessary combinations
- **Run coverage once** - Only on one OS/version combination

## Examples

### Example 1: New Perl Module

```
# In your new Perl module directory
cd My-Module/

# Create cpanfile
echo "requires 'perl', '5.036';" > cpanfile

# Auto-detect and generate
ghgen generate --auto

# Review and commit
cat .github/workflows/perl-ci.yml
git add .github/workflows/perl-ci.yml cpanfile
git commit -m "Add CI workflow"
git push
```

### Example 2: Optimize Existing Project

```
# Clone project
git clone https://github.com/user/project.git
cd project/

# Analyze with cost estimation
ghgen analyze --estimate

# Review suggestions, then fix
ghgen analyze --fix

# Review changes
git diff .github/workflows/

# Commit improvements
git add .github/workflows/
git commit -m "Optimize CI: add caching, update actions, add permissions"
git push
```

### Example 3: Multi-Language Project

```
# Project with both Node.js and Docker
cd fullstack-app/

# Generate Node.js workflow
ghgen generate --type=node --output=.github/workflows/frontend-ci.yml

# Generate Docker workflow
ghgen generate --type=docker --output=.github/workflows/backend-build.yml

# Analyze both
ghgen analyze
```

### Example 4: Custom Perl Testing Matrix

```
# Interactive customization
ghgen generate --type=perl --customize

# Choose:
# Perl versions: 5.36, 5.38, 5.40 (skip older)
# OS: Ubuntu, macOS (skip Windows if not needed)
# Perl::Critic: Yes
# Coverage: Yes
# Branches: main

# Or without prompts: no Windows, newest two Perls
ghgen generate --type=perl --os=linux,macos --versions=5.40,5.42
```

### Example 5: CI Quality Gate

Add workflow quality checks to your CI:

```
# .github/workflows/ci-quality.yml
name: CI Quality Check

on:
  pull_request:
    paths:
      - '.github/workflows/**'

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - name: Install GHGen
        run: cpanm --notest App::GHGen
      - name: Check workflows
        run: |
          if ! ghgen analyze; then
            echo "::error::Workflow quality issues found"
            echo "Run 'ghgen analyze --fix' locally to fix"
            exit 1
          fi
```

## Command Reference

### Generate

```
ghgen generate [OPTIONS]
```

Generate a new GitHub Actions workflow.

**Options:**

- `--auto, -a`

    Auto-detect project type from repository contents.

- `--type=TYPE, -t TYPE`

    Specify project type: `perl`, `node`, `python`, `rust`, `go`, `ruby`,
    `docker`, `static`.

- `--customize, -c`

    Enable interactive customization mode.

- `--interactive, -i`

    Interactively select project type from menu.

- `--output=FILE, -o FILE`

    Specify output file (default: .github/workflows/TYPE-ci.yml).

- `--list, -l`

    List all available workflow types with descriptions.

- `--os=LIST`

    Comma-separated operating systems for Perl workflows: `linux`, `macos`,
    `windows` (default: all three).  Overrides the OS choice made with
    `--customize`.

- `--versions=LIST`

    Comma-separated language versions to test against.  Overrides the defaults
    described in ["Choosing Operating Systems and Versions"](#choosing-operating-systems-and-versions).

- `--timeout=MINUTES`

    Job `timeout-minutes` for Perl workflows (default: 60).

**Examples:**

```
ghgen generate --auto
ghgen generate --type=perl --customize
ghgen generate --interactive
ghgen generate --type=node --output=custom.yml
ghgen generate --type=perl --os=linux,macos --versions=5.40,5.42
```

### Analyze

```
ghgen analyze [OPTIONS]
```

Analyze existing workflows for issues and optimization opportunities.

**Options:**

- `--fix, -f`

    Automatically apply fixes to detected issues.

- `--estimate, -e`

    Show cost estimates and potential savings.

**Examples:**

```
ghgen analyze
ghgen analyze --fix
ghgen analyze --estimate
ghgen analyze --fix --estimate
```

## Troubleshooting

### Installation Issues

**Problem:** `cpanm` fails to install dependencies

**Solution:**

```
# Install build tools first
# On Debian/Ubuntu:
sudo apt-get install build-essential

# On macOS:
xcode-select --install

# Then retry
cpanm App::GHGen
```

### Generation Issues

**Problem:** "No .github/workflows directory"

**Solution:**

```
mkdir -p .github/workflows
ghgen generate --auto
```

**Problem:** Auto-detect doesn't find my project type

**Solution:**

```
# Specify type explicitly
ghgen generate --type=perl

# Or ensure indicator files exist
touch cpanfile  # for Perl
touch package.json  # for Node.js
```

### Analysis Issues

**Problem:** "Failed to parse YAML"

**Solution:**

```
# Validate YAML syntax first
yamllint .github/workflows/*.yml

# Fix YAML errors, then retry
ghgen analyze
```

**Problem:** Cost estimates seem wrong

**Solution:**

Cost estimates are approximations based on:

- Typical commit/PR frequency
- Average workflow duration
- Standard GitHub Actions pricing

Actual costs depend on your specific usage patterns.

### Auto-Fix Issues

**Problem:** Auto-fix didn't fix everything

**Solution:**

Some issues can't be auto-fixed:

- Complex workflow logic
- Custom actions
- Project-specific configurations

Review the remaining suggestions and apply manually.

### GitHub Action Issues

**Problem:** "Permission denied" errors

**Solution:**

```
# Ensure correct permissions in workflow
permissions:
  contents: write        # For auto-fix
  pull-requests: write   # For comments
```

**Problem:** Action not triggering

**Solution:**

```
# For scheduled workflows, ensure:
on:
  schedule:
    - cron: '0 9 * * 1'
  workflow_dispatch:  # Allows manual trigger

# Test with manual trigger first
```

## Dependencies

### Runtime Dependencies

- Perl 5.36 or higher
- [YAML::XS](https://metacpan.org/pod/YAML%3A%3AXS) - Fast YAML parsing and generation
- [Path::Tiny](https://metacpan.org/pod/Path%3A%3ATiny) - File and directory operations
- [Term::ANSIColor](https://metacpan.org/pod/Term%3A%3AANSIColor) - Colored terminal output
- [Getopt::Long](https://metacpan.org/pod/Getopt%3A%3ALong) - Command-line option parsing
- [Readonly](https://metacpan.org/pod/Readonly) - Named constants

### Test Dependencies

- [Test::More](https://metacpan.org/pod/Test%3A%3AMore) - Testing framework
- [Test::Exception](https://metacpan.org/pod/Test%3A%3AException) - Exception testing

### Optional Dependencies

- [Pod::Markdown](https://metacpan.org/pod/Pod%3A%3AMarkdown) - For generating README from POD

## See Also

- [GitHub Marketplace Releases](https://github.com/marketplace/actions/ghgen-workflow-analyzer)
- [Test Dashboard](https://nigelhorne.github.io/App-GHGen/coverage/)
- [App::Test::Generator](https://metacpan.org/pod/App%3A%3ATest%3A%3AGenerator)

### GitHub Actions Documentation

- [Workflow Syntax](https://docs.github.com/actions/reference/workflow-syntax-for-github-actions)
- [GitHub Actions Pricing](https://docs.github.com/billing/managing-billing-for-github-actions)
- [Security Hardening](https://docs.github.com/actions/security-guides/security-hardening-for-github-actions)
- [Caching Dependencies](https://docs.github.com/actions/using-workflows/caching-dependencies-to-speed-up-workflows)

### Related Tools

- [act](https://github.com/nektos/act) - Run GitHub Actions locally
- [actionlint](https://github.com/rhysd/actionlint) - Linter for GitHub Actions
- [yamllint](https://github.com/adrienverge/yamllint) - YAML linter

## Repository

[https://github.com/nigelhorne/App-GHGen](https://github.com/nigelhorne/App-GHGen)

## Contributing

Contributions are welcome! GHGen is open source and hosted on GitHub.

### Ways to Contribute

- **Report bugs** - [GitHub Issues](https://github.com/nigelhorne/App-GHGen/issues)
- **Suggest features** - Open an issue with your idea
- **Add language support** - Contribute new workflow templates
- **Improve documentation** - Fix typos, add examples
- **Submit pull requests** - Code contributions

### Development Setup

```
# Fork and clone
git clone https://github.com/nigelhorne/ghgen.git
cd ghgen

# Install dependencies
cpanm --installdeps .

# Run tests
prove -lr t/

# Make changes
# ... edit files ...

# Test your changes
perl -Ilib bin/ghgen generate --type=perl
prove -lr t/

# Commit and push
git add .
git commit -m "Description of changes"
git push origin your-branch

# Open pull request on GitHub
```

### Adding a New Language

To add support for a new language:

1\. Create generator function in `lib/App/GHGen/Generator.pm`

2\. Add detection logic in `lib/App/GHGen/Detector.pm`

3\. Add customization in `lib/App/GHGen/Interactive.pm`

4\. Add tests in `t/`

5\. Update documentation

## Support

This module is provided as-is without any warranty.

Please report any bugs or feature requests to `bug-app-ghgen at rt.cpan.org`,
or through the web interface at
[http://rt.cpan.org/NoAuth/ReportBug.html?Queue=App-GHGen](http://rt.cpan.org/NoAuth/ReportBug.html?Queue=App-GHGen).
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

```
perldoc App::GHGen
```

You can also look for information at:

### Getting Help

- [GitHub Issues](https://github.com/nigelhorne/App-GHGen/issues) - Bug reports and feature requests
- [GitHub Discussions](https://github.com/nigelhorne/App-GHGen/discussions) - Questions and community
- Email: [njh@nigelhorne.com](mailto:njh@nigelhorne.com)

### Commercial Support

For commercial support, consulting, or custom development, contact the author.

## Programmatic Interface

`App::GHGen` itself only carries the release version.  The programmatic
interface lives in the submodules, each documented in its own POD:

- [App::GHGen::Generator](https://metacpan.org/pod/App%3A%3AGHGen%3A%3AGenerator) - `generate_workflow`, `list_workflow_types`, `parse_os_list`, `parse_version_list`
- [App::GHGen::PerlCustomizer](https://metacpan.org/pod/App%3A%3AGHGen%3A%3APerlCustomizer) - `generate_custom_perl_workflow`, `detect_perl_requirements`
- [App::GHGen::Detector](https://metacpan.org/pod/App%3A%3AGHGen%3A%3ADetector) - `detect_project_type`, `get_project_indicators`
- [App::GHGen::Analyzer](https://metacpan.org/pod/App%3A%3AGHGen%3A%3AAnalyzer) - `analyze_workflow`, `find_workflows`
- [App::GHGen::Fixer](https://metacpan.org/pod/App%3A%3AGHGen%3A%3AFixer) - `apply_fixes`, `fix_workflow`, `can_auto_fix`
- [App::GHGen::CostEstimator](https://metacpan.org/pod/App%3A%3AGHGen%3A%3ACostEstimator) - `estimate_current_usage`, `estimate_savings`
- [App::GHGen::Reporter](https://metacpan.org/pod/App%3A%3AGHGen%3A%3AReporter) - GitHub Action comment formatting
- [App::GHGen::Interactive](https://metacpan.org/pod/App%3A%3AGHGen%3A%3AInteractive) - `customize_workflow` and the prompts

#### Api Specification

##### Input

```
# App::GHGen exports no functions and takes no arguments.
{ }
```

##### Output

```perl
# The release version, available as $App::GHGen::VERSION or
# App::GHGen->VERSION.
{ VERSION => { type => 'scalar', matches => qr/\A\d+\.\d+\z/ } }
```

#### Formal Specification

```
VERSION : seq CHAR           (the release version, e.g. "0.15")

∀ m ∈ { App::GHGen::* } • m.VERSION = App::GHGen.VERSION
```

## Author

Nigel Horne <njh@nigelhorne.com>

[https://github.com/nigelhorne](https://github.com/nigelhorne)

## Contributors

Thanks to all contributors who have helped improve GHGen!

See [https://github.com/nigelhorne/App-GHGen/graphs/contributors](https://github.com/nigelhorne/App-GHGen/graphs/contributors)

## Copyright and License

Copyright 2025-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
