load helpers

setup() { cd "$BATS_TEST_TMPDIR"; }

# <default> <engines.node> <expected>
picks() {
    jq -n --arg node "$2" '{engines: {node: $node}}' >package.json
    run "$BIN/node-version" "$1" package.json
    echo "node-version '$1' with engines '$2': got '$output', expected '$3'"
    [ "$status" -eq 0 ]
    [ "$output" = "$3" ]
}

@test "keeps the default when all of it fits" {
    picks 24 '>=22.12.0' 24
    picks 24.24.0 '>=24.24.0' 24.24.0
    picks 22 '^18 || ^20 || ^22' 22
    picks 22 '*' 22
    picks 22.x '18 - 22' 22.x
    picks 24 '>=0.10.0' 24
    picks 22 '>=18 || >=20' 22
    picks 22 '<22.5.0 || >=22.5.0' 22
}

@test "raises the start of the default to the minimum in engines" {
    picks 22 '>=22.12.0' '>=22.12.0 <23.0.0'
    picks 24 '^24.24.0' '>=24.24.0 <25.0.0'
    picks 22 '22.3.x || >=22.12.0' '>=22.12.0 <23.0.0'
}

@test "takes the lowest newer major version that fits when engines needs a newer Node" {
    picks 22 '>=24.24.0' '>=24.24.0 <25.0.0'
    picks 22.12.0 '>=24' '>=24.0.0 <25.0.0'
    picks 20 '^18 || ^22.3 || >=24' '>=22.3.0 <23.0.0'
    picks 22 '>22' '>=23.0.0 <24.0.0'
    picks 22 '~24.3.1' '>=24.3.1 <24.4.0'
    picks 22 '24' '>=24.0.0 <25.0.0'
    picks 23 '^22 || >=26' '>=26.0.0 <27.0.0'
}

@test "never picks an older Node than the default" {
    picks 22 16.x 22
    picks 22 '<22.5.0' 22
    picks 22 22.0.0 22
    picks 22 '>=18 <=22.11.0' 22
    picks 22 '>=22.5.0 <=22.11.0' '>=22.5.0 <23.0.0'
    picks 24 '^18.0.0 || ^20.0.0 || ^22.0.0' 24
    picks 24 '>=18 <22.5.0' 24
    picks 24 '18.2.0 - 20.4.1' 24
}

@test "reads the spellings that npm allows" {
    picks 22 '>= 24.1' '>=24.1.0 <25.0.0'
    picks 22 '  >=v24.1.0  ' '>=24.1.0 <25.0.0'
    picks 22 '=24.1.0' '>=24.1.0 <24.1.1'
    picks 22 '24.x||26.x' '>=24.0.0 <25.0.0'
    picks 22 '>=24.0.0-rc.1' '>=24.0.0 <25.0.0'
    picks 22 '24.1.0 - 26' '>=24.1.0 <25.0.0'
}

@test "keeps a default that is not a version range" {
    picks 'lts/*' '>=24.24.0' 'lts/*'
    picks latest '>=24.24.0' latest
}

@test "keeps the default when engines is not a range that it can read" {
    picks 22 'lts/*' 22
    picks 22 '>=24<26' 22
    picks 22 '24-26' 22
    picks 22 '>=26 <24' 22
    picks 22 '>=999999999999' 22
}

@test "never prints upstream's text" {
    picks 22 $'>=24\nnode=evil' 22
    picks 22 $'>=24\n>=24.1' '>=24.1.0 <25.0.0'
    picks 22 '>=24.0.0-$(id)' 22
    picks 22 '>=24.0.0-rc::set-output' 22
}

@test "keeps the default without a usable engines.node" {
    run "$BIN/node-version" 22 package.json
    [ "$status" -eq 0 ]
    [ "$output" = 22 ]
    for content in '{}' '{"engines": {"npm": ">=10"}}' '{"engines": ["node >= 24"]}' \
        '{"engines": {"node": 24}}' '{"engines": {"node": ""}}' '[]' 'not JSON'; do
        printf '%s\n' "$content" >package.json
        run "$BIN/node-version" 22 package.json
        echo "$content: $output"
        [ "$status" -eq 0 ]
        [ "$output" = 22 ]
    done
}

# A read of a named pipe waits until someone writes to it, like a read of a
# device that never ends. The write below ends the wait if the script does read it.
@test "keeps the default when package.json is not a regular file" {
    mkfifo package.json
    "$BIN/node-version" 22 package.json >out 3>&- &
    pid=$!
    for _ in $(seq 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$pid" 2>/dev/null; then
        : >package.json
        echo "still running after 5 seconds"
        false
    fi
    [ "$(cat out)" = 22 ]
}

@test "keeps the default when engines.node is too long" {
    { printf '{"engines": {"node": ">=24'; head -c 2000000 /dev/zero | tr '\0' ' '; printf '"}}'; } >package.json
    run "$BIN/node-version" 22 package.json
    [ "$status" -eq 0 ]
    [ "$output" = 22 ]
}

@test "each workflow sets up the Node version that the script picks" {
    for name in sync check release; do
        file="$BATS_TEST_DIRNAME/../.github/workflows/$name.yml"
        echo "$name.yml"
        [ "$(yq -r '.jobs[].steps[] | select(.uses // "" | test("^actions/setup-node@")) | .with["node-version"]' "$file")" = \
            '${{ steps.node.outputs.version }}' ]
        [ "$(yq -r '.jobs[].steps[] | select(.id == "node") | .env.NODE' "$file")" = \
            '${{ steps.config.outputs.node }}' ]
        printf '{"engines": {"node": ">=24.24.0"}}' >package.json
        script="$(yq -r '.jobs[].steps[] | select(.id == "node") | .run' "$file")"
        : >output
        NODE=22 GITHUB_OUTPUT=output bash -e -c "${script//..\/kit\/bin/$BIN}"
        [ "$(cat output)" = 'version=>=24.24.0 <25.0.0' ]
    done
}

@test "a wrong number of arguments exits 2" {
    run "$BIN/node-version" 22
    [ "$status" -eq 2 ]
}
