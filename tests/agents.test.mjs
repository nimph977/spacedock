import { test } from "node:test"
import { execFileSync } from "node:child_process"

test("the agent scanner reads only bounded, relevant data", () => {
  execFileSync("python3", ["-B", "-S", "tests/agents_test.py"], {
    cwd: new URL("..", import.meta.url), timeout: 10000, stdio: "pipe"
  })
})
