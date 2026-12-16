# Repository-local run archive. Invoked by logs.sh and the two read commands.
use strict;
use warnings;
use Fcntl qw(:DEFAULT :flock O_NOFOLLOW);
use JSON::PP;
use Time::HiRes qw(time sleep clock_gettime CLOCK_MONOTONIC);
use POSIX qw(strftime);
use Encode qw(decode_utf8 encode_utf8);
use File::Temp qw(tempfile);
use IO::Select;

umask 0077;
my $json = JSON::PP->new->utf8->canonical;
my $command = shift;
# The parent sends a status line on fd 5 when a wait begins, an empty line
# to cancel it and "done" after its final write. EOF also covers SIGKILL.
if ($command eq 'capture') {
    open(my $out,'<&=3') && open(my $err,'<&=4') && open(my $end,'<&=5') or die "$!\n";
    my $inputs = IO::Select->new($out,$err,$end);
    my @logs;
    for my $path (@ARGV) {
        sysopen(my $fh,$path,O_CREAT|O_WRONLY|O_APPEND|O_NOFOLLOW,0600)
            or do { warn "polyship: warning: cannot write $path: $!\n"; next };
        $fh->autoflush(1);
        push @logs,$fh;
    }
    STDOUT->autoflush(1);
    STDERR->autoflush(1);
    # Keep recording if the caller closes a short pipeline (e.g. head).
    local $SIG{PIPE} = 'IGNORE';
    open(my $ready,'>&=9') or die "$!\n";
    print $ready "ready\n" or die "$!\n";
    close $ready or die "$!\n";
    my $emit = sub {
        my ($dst,$buf) = @_;
        print {$dst} $buf;
        for my $log (@logs) {
            print {$log} $buf or warn "polyship: warning: cannot write log: $!\n";
        }
    };
    my $minute = 60;
    my ($start,$next,$done);
    my ($control,$status) = ('','');
    my %drained;
    while ($inputs->count) {
        my $delay = $status ? $next - clock_gettime(CLOCK_MONOTONIC) : undef;
        $delay = 0 if $done || (defined $delay && $delay < 0);
        my @ready = $inputs->can_read($delay);
        last if $done && !@ready;
        for my $src (@ready) {
            my $n = sysread($src,my $buf,65536);
            defined $n or die "$!\n";
            if ($src == $end) {
                $control .= $buf;
                while ($control =~ s/\A([^\n]*)\n//) {
                    $status = $1;
                    $start = clock_gettime(CLOCK_MONOTONIC);
                    $next = $start + $minute;
                }
                if (!$n || $status eq 'done') { $inputs->remove($end); $done=1 }
                next;
            }
            if (!$n) { $inputs->remove($src); next }
            $emit->($src == $out ? \*STDOUT : \*STDERR, $buf);
            # A daemon may keep writing after the parent exits. Allow much
            # more than a pipe's backlog, then stop accepting new output.
            $inputs->remove($src) if $done && ($drained{$src} += $n) >= 16*1024*1024;
        }
        # A busy stream must not postpone the timer. Skip missed ticks after a pause.
        next if $done || !$status;
        my $now = clock_gettime(CLOCK_MONOTONIC);
        if ($now >= $next) {
            my $minutes = int(($now - $start) / $minute);
            $emit->(\*STDERR, "$status (${minutes}m)\n");
            $next = $start + ($minutes+1) * $minute;
        }
    }
    exit 0;
}
my $common = shift;
my $root = "$common/polyship/logs";
my $journal = "$root/polyship.log";
my $now = int(time * 1000);
my $day = qr/\d{4}-\d\d-\d\d/;
my $run = qr/\d{6}-([0-9a-f]{8})/;
my $detail = qr/(?:ship|merge|review|tests(?:-\d+)?|conflict-\d+)\.log/;

sub fail { print STDERR "polyship: @_\n"; exit 2 }
sub stamp { strftime('%Y-%m-%dT%H:%M:%S',gmtime($_[0]/1000)) . sprintf('.%03dZ', $_[0]%1000) }
sub private_dir {
    my ($dir,$create,$skip) = @_;
    mkdir $dir if $create && !-e $dir;
    return 0 unless -e $dir || -l $dir;
    my @s = lstat $dir;
    unless (@s && -d _ && $s[4] == $< && !($s[2] & 0077)) {
        my $message = "unsafe log directory $dir (check the owner and private permissions)";
        fail($message) unless $skip;
        warn "polyship: warning: skipping $message\n";
        return 0;
    }
    return 1;
}
sub entries {
    opendir(my $dh, shift) or die "$!\n";
    return grep { !/^\./ } readdir $dh;
}
if ($command eq 'scratch') {
    # Lock before writing our marker. A concurrent startup may see the new
    # directory, but cannot collect it between creation and lock acquisition.
    my $gd = $common;
    my $marker = "polyship temporary output v1\n";
    open(my $owner,'>&=7') or die "$!\n";
    flock($owner,LOCK_EX) or die "$!\n";
    print $owner $marker or die "$!\n";
    close $owner or die "$!\n";
    opendir(my $dh,$gd) or die "$!\n";
    for my $name (grep { /\A\.polyship\.[a-zA-Z0-9]{8}\z/ } readdir $dh) {
        my $dir = "$gd/$name";
        next unless private_dir($dir,0,1) && -f "$dir/owner";
        sysopen(my $file,"$dir/owner",O_RDONLY|O_NOFOLLOW) or next;
        next unless flock($file,LOCK_EX|LOCK_NB) && (<$file>//'') eq $marker;
        unlink map { "$dir/$_" } qw(owner stage ship.log live out err end ready);
        rmdir $dir;
    }
    exit 0;
}
sub read_result {
    my ($dir) = @_;
    return unless -f "$dir/result.json" && !-l "$dir/result.json";
    sysopen(my $fh, "$dir/result.json", O_RDONLY|O_NOFOLLOW) or return;
    local $/;
    my $r = eval { $json->decode(<$fh>) };
    return unless ref($r) eq 'HASH' && ($r->{schema_version}//0)==1
        && ($r->{command}//'') =~ /\A(?:ship|merge)\z/
        && ($r->{run_id}//'') =~ /\A[a-f0-9]{8}\z/ && $dir =~ /-\Q$r->{run_id}\E\z/
        && ($r->{pid}//'') =~ /\A[1-9]\d*\z/ && ($r->{started_ms}//'') =~ /\A\d+\z/
        && ref($r->{tests}) eq 'ARRAY' && ref($r->{stages}) eq 'ARRAY' && ref($r->{queue}) eq 'HASH';
    return $r;
}
sub save_result {
    my ($dir,$r) = @_;
    my ($fh,$path) = tempfile('.result-XXXXXXXX',DIR=>$dir,UNLINK=>1);
    print $fh $json->encode($r),"\n" or die "$!\n";
    close $fh or die "$!\n";
    rename $path,"$dir/result.json" or die "$!\n";
}
# A live owner must also hold this attempt's lock. Neither a recycled PID
# nor a child briefly holding a copy of the descriptor is sufficient.
sub active {
    my ($dir,$r) = @_;
    # A follower waits through the final journal write, even if result.json
    # already contains the exit status.
    return 0 unless $r;
    return 0 unless kill 0,$r->{pid};
    return 0 unless -f "$dir/.active" && !-l "$dir/.active";
    sysopen(my $fh,"$dir/.active",O_RDONLY|O_NOFOLLOW) or return 0;
    return 0 if flock($fh,LOCK_SH|LOCK_NB);
    die "cannot check run lock: $!\n" unless $!{EWOULDBLOCK};
    return 1;
}
sub run_info {
    my ($dir) = @_;
    my $r = read_result($dir) or return;
    if ($r->{result} eq 'running') {
        if (active($dir,$r)) {
            $r->{duration_ms} = $now - $r->{started_ms};
        } else {
            $r->{result} = 'interrupted';
        }
    }
    return [$dir,$r];
}
sub runs {
    my ($seen) = @_;
    my @rows;
    my $cut = substr(stamp($now - 90*86400000),0,10);
    for my $date (grep { /^$day\z/ } entries($root)) {
        next unless private_dir("$root/$date",0,1);
        for my $name (entries("$root/$date")) {
            next unless $name =~ /^$run\z/;
            my $dir = "$root/$date/$name";
            $seen->{$1}=1 if $seen;
            next unless private_dir($dir,0,1);
            # On automatic prune, a recent summary cannot expire or count
            # against the transcript budget. Avoid decoding its JSON.
            next if $seen && $date gt $cut && !-e "$dir/ship.log" && !-e "$dir/merge.log";
            my $row = run_info($dir) or next;
            push @rows,$row;
        }
    }
    return sort { $b->[1]{started_ms} <=> $a->[1]{started_ms} || $b->[0] cmp $a->[0] } @rows;
}
sub archive_lock {
    my ($name) = @_;
    sysopen(my $lock,"$root/$name",O_CREAT|O_WRONLY|O_NOFOLLOW,0600) or die "$!\n";
    flock $lock, LOCK_EX or die "$!\n";
    return $lock;
}
# Only remove known files of recognized, inactive runs. Never recurse.
sub prune {
    my ($seen) = @_;
    my $bytes = 0;
    my $cut = stamp($now - 90*86400000);
    my %active;
    for (runs($seen)) {
        my ($dir,$r) = @$_;
        if ($r->{result} eq 'running') { $active{$r->{run_id}}=1; next }
        my $age = $now - ($r->{finished_ms}//$r->{started_ms});
        my @files = grep { /^$detail\z/ && !-l "$dir/$_" && -f "$dir/$_" } entries($dir);
        my $size = 0;
        $size += -s "$dir/$_" for @files;
        if ($age >= 7*86400000 || $bytes + $size > 500*1024*1024) {
            unlink "$dir/$_" or die "$!\n" for @files;
        } else {
            $bytes += $size;
        }
        next if $age < 90*86400000;
        unlink "$dir/result.json" or die "$!\n";
        unlink "$dir/.active" if -f "$dir/.active" && !-l "$dir/.active";
        rmdir $dir;
        rmdir substr($dir,0,rindex($dir,'/'));
    }
    return unless -f $journal;
    my $lock = archive_lock('.lock');
    sysopen(my $in,$journal,O_RDONLY|O_NOFOLLOW) or die "$!\n";
    my $first = <$in>;
    return unless defined $first && $first lt $cut;
    seek($in,0,0) or die "$!\n";
    my ($out,$tmp) = tempfile('.journal-XXXXXXXX',DIR=>$root,UNLINK=>1);
    while (<$in>) {
        next if $_ lt $cut && / run=(\w+) / && !$active{$1};
        print $out $_ or die "$!\n";
    }
    close $out or die "$!\n";
    rename $tmp,$journal or die "$!\n";
}

sub field {
    my ($val) = @_;
    return $val if $val =~ m{\A[a-zA-Z0-9_./:+-]+\z};
    return $json->encode($val);
}
sub record {
    my ($dir,$r,$event,%fields) = @_;
    save_result($dir,$r);
    my $level = $fields{exit_code} || ($fields{result}//'') eq 'failed' ? 'ERROR' : 'INFO';
    my $line = join(' ',stamp($now),$level,"run=$r->{run_id}","event=$event",
        map { "$_=".field($fields{$_}) } sort keys %fields);
    my $lock = archive_lock('.lock');
    sysopen(my $out,$journal,O_CREAT|O_WRONLY|O_APPEND|O_NOFOLLOW,0600) or die "$!\n";
    print $out "$line\n" or die "$!\n";
    close $out or die "$!\n";
}
sub random_hex {
    my ($bytes) = @_;
    sysopen(my $rand,'/dev/urandom',O_RDONLY) or die "$!\n";
    read($rand,my $buf,$bytes)==$bytes or die "$!\n";
    return unpack('H*',$buf);
}
# A checkout owns its pointer. Git removes it with the worktree even when
# another checkout later reuses the same path. Never fall back to an older run.
sub latest_run {
    my ($gd) = @_;
    my $path = "$gd/polyship-last-run";
    return unless -f $path && !-l $path;
    sysopen(my $fh,$path,O_RDONLY|O_NOFOLLOW) or return;
    my $ref = <$fh>;
    return unless defined $ref && $ref =~ m{\A(($day)/$run)\n?\z};
    my ($dir,$date) = ("$root/$1",$2);
    return unless private_dir("$root/$date") && private_dir($dir);
    return run_info($dir);
}
sub start {
    my ($cmd,$mode,$pid,$gd,$branch,$target,$version,$owner) = @_;
    open(my $live,">&=7") or die "cannot open run lock: $!\n";
    flock($live,LOCK_EX) or die "cannot lock run: $!\n";
    my $lock = archive_lock('.prune');
    my %seen;
    prune(\%seen);
    my $date = substr(stamp($now),0,10);
    private_dir("$root/$date",1) or die "$!\n";
    my $id = random_hex(4);
    $id = random_hex(4) while $seen{$id};
    my $dir = "$root/$date/".strftime('%H%M%S',gmtime($now/1000))."-$id";
    mkdir $dir or die "$!\n";
    link $owner,"$dir/.active" or die "cannot publish run lock: $!\n";
    # A follower can arrive as soon as result.json appears, before either
    # writer has opened the transcript. Give it the right file from byte 0.
    if ($mode eq 'full') {
        sysopen(my $fh,"$dir/$cmd.log",O_WRONLY|O_CREAT|O_EXCL,0600) or die "$!\n";
    }
    my ($wt) = $gd =~ m{([^/]+)\z};
    my $r = {schema_version=>1, run_id=>$id, command=>$cmd, mode=>$mode, pid=>0+$pid,
        branch=>$branch, target=>$target, worktree=>decode_utf8($wt), polyship_version=>$version,
        result=>'running', started_ms=>$now, started_at=>stamp($now), stages=>[], tests=>[],
        queue=>{wait_ms=>0,target_changes=>0}, conflicts=>0};
    record($dir,$r,"$cmd.start",branch=>$branch,target=>$target,mode=>$mode);
    my ($fh,$tmp) = tempfile('.last-run-XXXXXXXX',DIR=>$gd,UNLINK=>1);
    print $fh substr($dir,length("$root/")),"\n" or die "$!\n";
    close $fh or die "$!\n";
    rename $tmp,"$gd/polyship-last-run" or die "$!\n";
    print "$dir\n";
}

# Worktrunk owns the rebase and the gate. Only split an identifiable hook
# block in a full transcript. A refusal or a conflict may precede any test.
# These markers affect diagnostics only, never a merge decision.
sub hook_output {
    my ($dir,$offset,$attempt) = @_;
    sysopen(my $in,"$dir/merge.log",O_RDONLY|O_NOFOLLOW) or return;
    seek($in,$offset,0) or return;
    my $out;
    while (<$in>) {
        if (/^◎ Running pre-merge / && !$out) {
            my $file = $attempt == 1 ? 'tests.log' : "tests-$attempt.log";
            sysopen($out,"$dir/$file",O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600) or die "$!\n";
        }
        next unless $out;
        return 'passed' if /^◎ Merging /;
        print $out $_ or die "$!\n";
        return 'failed' if /^✗ pre-merge command failed/;
    }
    return $out ? 'unknown' : undef;
}

sub update {
    my ($dir,$event,@args) = @_;
    my $suffix = substr($dir,length("$root/"));
    fail("invalid run directory") unless $dir eq "$root/$suffix" && $suffix =~ m{\A($day)/$run\z}
        && private_dir("$root/$1") && private_dir($dir);
    my $r = read_result($dir) or fail("missing result in $dir");
    my $tests = $r->{tests};
    my $q = $r->{queue};
    my %fields;
    if ($event eq 'report') {
        my $hint="polyship logs $r->{run_id}";
        my $extra = $r->{mode} eq 'summary' ? ' (summary, use -o logs=full to archive output)' : '';
        print STDERR "polyship: queue wait $q->{wait_ms} ms";
        for my $test (@{$r->{gate_requests}||[]}) {
            next unless exists $test->{requested_ms};
            print STDERR ", gate requested ($test->{reason}, time unknown)";
        }
        print STDERR "\npolyship: $hint$extra\n";
        return;
    }
    if ($event eq 'stage') {
        my ($name,$rc,@meta) = @args;
        if (my $old = $r->{stages}[-1]) {
            my $ms = $old->{duration_ms} = $now - $old->{started_ms};
            $old->{exit_code} = 0+$rc;
            my %end = (duration_ms=>$ms,exit_code=>0+$rc);
            if ($old->{name} eq 'tests') {
                my $test = $tests->[-1];
                $test->{duration_ms}=$ms;
                $end{result}=$test->{result}=$rc ? 'failed' : 'passed';
                $end{attempt}=$test->{attempt};
            }
            record($dir,$r,"$old->{name}.finish",%end);
        }
        return unless $name;
        my $stage = {name=>$name,started_ms=>$now};
        push @{$r->{stages}}, $stage;
        if ($name eq 'review') {
            @fields{qw(agent model effort)}=@meta;
            $r->{review}={%fields};
        } elsif ($name eq 'tests') {
            @fields{qw(base head reason)}=@meta;
            $fields{attempt}=1;
            push @$tests,{%fields,started_ms=>$now,used_for_merge=>JSON::PP::false};
        } elsif ($name eq 'conflict') {
            $fields{round}=++$r->{conflicts};
        }
        $event="$name.start";
    } elsif ($event eq 'lock.wait') {
        $q->{waiting_since_ms}=$now;
    } elsif ($event eq 'lock.acquired') {
        my $start = delete $q->{waiting_since_ms};
        $fields{wait_ms} = $args[0] && defined $start ? $now-$start : 0;
        $q->{wait_ms} += $fields{wait_ms};
    } elsif ($event eq 'gate.request') {
        my ($base,$head,$try,$round,$custom) = @args;
        my $initial = @$tests && exists $tests->[0]{started_ms} ? $tests->[0] : {};
        my $moved = $initial->{base} && $initial->{base} ne $base;
        my $reason = $try>1 ? 'push_rejected' : $round>1 ? 'conflict_resolved' :
            $custom ? 'custom_test' : $moved ? 'target_changed' :
            !$initial->{head} ? 'initial' : $initial->{head} ne $head ? 'head_changed' : 'fast_path_refused';
        if ($moved && ($q->{last_base}//'') ne $base) {
            ++$q->{target_changes};
            record($dir,$r,'target.changed',from=>$q->{last_base}//$initial->{base},to=>$base);
        }
        $q->{last_base}=$base;
        my $number = 1 + @{$r->{gate_requests}||[]} + (exists $initial->{started_ms} ? 1 : 0);
        %fields=(reason=>$reason,base=>$base,head=>$head,attempt=>$number);
        $r->{gate_offset}=(-s "$dir/merge.log")//0 if $r->{mode} eq 'full';
        push @{$r->{gate_requests}},{%fields,requested_ms=>$now};
    } elsif ($event eq 'gate.return') {
        my $gate=$r->{gate_requests}[-1] or return;
        $gate->{returned_ms}=$now;
        $gate->{merge_exit_code}=0+$args[0];
        $fields{merge_exit_code}=0+$args[0];
        if (defined(my $offset=delete $r->{gate_offset})) {
            my $result=hook_output($dir,$offset,$gate->{attempt});
            if ($result) {
                $fields{hook_result}=$result;
                push @$tests,{%$gate,result=>$result,duration_ms=>undef,
                    used_for_merge=>($result eq 'passed' && !$args[0] ? JSON::PP::true : JSON::PP::false)};
            }
        }
    } elsif ($event eq 'gate.reused') {
        $tests->[0]{used_for_merge}=JSON::PP::true if @$tests;
    } elsif ($event eq 'push.rejected') {
        $tests->[-1]{used_for_merge}=JSON::PP::false if @$tests;
    } elsif ($event eq 'finish') {
        my ($rc,$outcome)=@args;
        $r->{finished_ms}=$now;
        $r->{finished_at}=stamp($now);
        $fields{duration_ms}=$r->{duration_ms}=$now-$r->{started_ms};
        $fields{exit_code}=$r->{exit_code}=0+$rc;
        $fields{result}=$r->{result}=$rc ? 'failed' : $outcome;
        for my $s (@{$r->{stages}}) {
            $r->{review}{duration_ms}=$s->{duration_ms} if $s->{name} eq 'review';
        }
        $event="$r->{command}.finish";
    } else { fail("unknown run event") }
    record($dir,$r,$event,%fields);
}

sub history {
    my ($out) = @_;
    fail('usage: polyship history [--json]') if @_ > 1 || defined($out) && $out ne '--json';
    my @rows = -d $root ? runs() : ();
    if ($out) { print $json->encode([map { $_->[1] } @rows]),"\n"; return }
    print "RUN       START (UTC)          RESULT         TOTAL     WAIT   TESTS    BRANCH\n";
    for (@rows) {
        my $r=$_->[1];
        my $ms = 0;
        $ms += $_->{duration_ms}//0 for @{$r->{tests}};
        my $tests = (grep { defined $_->{duration_ms} } @{$r->{tests}}) ? $ms.'ms' : '-';
        $tests = $tests eq '-' ? '?' : $tests.'+?' if $r->{gate_requests};
        printf "%s  %-19s  %-12s %6s  %7s  %-8s %s\n", $r->{run_id},substr($r->{started_at},0,19),
            $r->{result},defined $r->{duration_ms} ? int($r->{duration_ms}/1000).'s' : '?',
            $r->{queue}{wait_ms}.'ms', $tests, encode_utf8($r->{branch});
    }
}

sub stream {
    my ($path,$follow,$dir,$id) = @_;
    fail("missing regular log file $path") unless -f $path && !-l $path;
    sysopen(my $fh,$path,O_RDONLY|O_NOFOLLOW) or fail("cannot open $path: $!");
    fail("not a regular log file") unless -f $fh;
    $|=1;
    while (1) {
        if ($id) {
            while (<$fh>) { print if / run=\Q$id\E / }
            seek $fh,0,1;
        } else {
            while (sysread($fh,my $buf,65536)) { print $buf }
        }
        last unless $follow;
        if ($dir) {
            my $r = read_result($dir);
            $follow = active($dir,$r);
        }
        sleep 0.2 if $follow;
    }
}
sub logs {
    my $gd=shift;
    my ($id,$stage,$path,$follow,$all,$prune);
    while (@_) {
        my $opt=shift;
        if ($opt eq '--path') { $path=1 }
        elsif ($opt eq '--follow') { $follow=1 }
        elsif ($opt eq '--all') { $all=1 }
        elsif ($opt eq '--prune') { $prune=1 }
        elsif ($opt eq '--stage' && @_ && $_[0] =~ /\A(?:tests|review|merge|conflict|ship)\z/) { $stage=shift }
        elsif (!$id && $opt =~ /\A[a-f0-9]{8}\z/) { $id=$opt }
        else { fail('usage: polyship logs [ID] [--stage tests|review|merge|conflict|ship] [--path|--follow] | --all | --prune') }
    }
    fail("incompatible log selectors") if ($prune && ($all || $stage || $id || $follow || $path))
        || ($all && ($id || $stage)) || ($path && $follow);
    if ($prune) {
        return unless -d $root;
        my $lock = archive_lock('.prune');
        prune();
        return;
    }
    if ($all) {
        fail("missing regular log file $journal") unless -f $journal && !-l $journal;
        if ($path) { print "$journal\n"; return }
        return stream($journal,$follow);
    }
    my @hits = !-d $root ? () : $id ? (grep { $_->[1]{run_id} eq $id } runs()) : latest_run($gd);
    fail('no matching archived run; try polyship history') unless @hits;
    fail("ambiguous run ID") if $id && @hits>1;
    my ($dir,$r)=@{$hits[0]};
    if ($path && !$stage) { print "$dir\n"; return }
    if (!$stage && ($r->{mode} eq 'summary' || !-f "$dir/$r->{command}.log")) {
        return stream($journal,1,$dir,$r->{run_id}) if $follow;
        print STDERR "polyship: no archived output (summary or expired), showing the run summary\n";
        my $exit = defined $r->{exit_code} ? " (exit $r->{exit_code})" : '';
        print "$r->{run_id}  $r->{started_at}  $r->{command}  $r->{result}$exit\n";
        print encode_utf8("$r->{branch} -> $r->{target}\n");
        for my $s (@{$r->{stages}}) {
            my $elapsed = defined $s->{duration_ms} ? "$s->{duration_ms} ms" : $r->{result};
            my $error = $s->{exit_code} ? " (exit $s->{exit_code})" : '';
            print "  $s->{name}  $elapsed$error\n";
        }
        print "  queue wait  $r->{queue}{wait_ms} ms (included in merge)\n";
        for my $gate (@{$r->{gate_requests}||[]}) {
            print "  gate requested  $gate->{reason} (time unknown)\n";
        }
        print "  total  $r->{duration_ms} ms\n" if defined $r->{duration_ms};
        return;
    }
    $stage //= $r->{command};
    my @files = sort { length($a)<=>length($b) || $a cmp $b }
        grep { /^\Q$stage\E(?:-\d+)?\.log\z/ && !-l "$dir/$_" } entries($dir);
    fail("no archived $stage output for $r->{run_id} (absent, expired or summary only)") unless @files;
    for my $f (@files) {
        if ($path) { print "$dir/$f\n"; next }
        stream("$dir/$f",$follow && $f eq $files[-1],$dir);
    }
}

# Readers report missing history without creating any directories.
my $create = $command eq 'start';
private_dir("$common/polyship",$create) && private_dir($root,$create);
if ($command eq 'start') {
    for (@ARGV[4..6]) { $_=decode_utf8($_) }
    start(@ARGV);
}
elsif ($command eq 'event') { my $dir=shift; update($dir,map {decode_utf8($_)} @ARGV) }
elsif ($command eq 'history') { history(@ARGV) }
elsif ($command eq 'logs') { logs(@ARGV) }
else { fail("unknown log operation") }
