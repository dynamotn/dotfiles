function remove_file --description "Remove files with some extra behaviors"
    set -l original_args $argv
    # Read by hand: argparse misses `r` in `-vr`, as it does not know `v`
    set -l recursive
    set -l force
    for arg in $argv
        string match -q -- -- $arg; and break
        string match -qr -- '^(-[a-zA-Z]*[rR]|--r)' $arg; and set recursive yes
        string match -qr -- '^(-[a-zA-Z]*f|--f)' $arg; and set force yes
    end

    # A recursive removal that is not forced asks before taking a repository
    if test -n "$recursive"; and test -z "$force"
        for f in (path filter -d -- $argv)
            for gitdir in (command find $f -mindepth 1 -name .git)
                if not __caran_confirm "Remove .git directory "(string replace $HOME '~' -- $gitdir)"?"
                    echo 'remove_file: cancelling.' >&2
                    return 1
                end
            end
        end
    end

    command rm $original_args
end
