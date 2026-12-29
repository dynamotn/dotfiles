function __caran_fzf_git_commit_search -d 'Show list commits by tree graph'
    __fish_is_git_repository; or return 1
    # fzf quotes what it puts in place of {}: a placeholder inside quotes of its
    # own would undo that, and run code written in a commit message.
    eval $FZF_GIT_COMMIT_SEARCH_COMMAND | __caran_fzf --ansi --preview-window=right:wrap \
        --preview='fish -c \'__fzf_complete_preview $argv[1] $argv[2] "Commit: $argv[3]"\' {} {1} {3..}' \
        | read -l select

    if not test -z "$select"
        set -l hash (echo $select | awk '{ print $1 }')
        echo "$hash"
    end

    commandline -f repaint
end
