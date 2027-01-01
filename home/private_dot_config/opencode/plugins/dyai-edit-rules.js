// opencode checks an edit by its path relative to the repository it runs in
// (../../.ssh/config), so a policy rule on ~/dir or /dir never matches. Write
// each one again for this repository when opencode starts, in its place: the
// last rule that matches wins.
import { realpathSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, relative } from "node:path";

// The rule as it is spelled, and with the links in its folder resolved.
const spellings = (path) => {
  const dir = dirname(`${path.split("*")[0]}x`);
  try {
    return [...new Set([path, realpathSync(dir) + path.slice(dir.length)])];
  } catch {
    return [path];
  }
};

const rewrite = (path, action, worktree) => {
  const fixed = path.split("*")[0];
  // In a repository below the folder of the rule, what is left of the rule
  // covers its files.
  if (`${worktree}/`.startsWith(fixed) && path !== fixed) {
    const rest = path.slice(fixed.length);
    // The worktrees are where agents work: asked about only outside their own.
    if (action === "ask" && worktree.slice(fixed.length).includes(".worktrees/")) return `../${rest}`;
    // "*" is the key of the default, which comes first.
    return rest === "*" ? "**" : rest;
  }
  return relative(worktree, path);
};

export const DyaiEditRules = async ({ worktree }) => ({
  config: async (config) => {
    const edit = config.permission?.edit;
    if (!edit || typeof edit !== "object") return;
    const rules = Object.entries(edit).flatMap(([pattern, action]) => {
      const path = pattern.replace(/^~(?=\/)/, homedir());
      // An allow is left as it is: written again inside its folder, it would
      // match the files outside the repository too.
      if (!path.startsWith("/") || action === "allow") return [[pattern, action]];
      return spellings(path).map((spelling) => [rewrite(spelling, action, worktree), action]);
    });
    // A key set twice would stay at its first place, before rules it must beat.
    const ordered = new Map();
    for (const [pattern, action] of rules) {
      ordered.delete(pattern);
      ordered.set(pattern, action);
    }
    config.permission.edit = Object.fromEntries(ordered);
  },
});
