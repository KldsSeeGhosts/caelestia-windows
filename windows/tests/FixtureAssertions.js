.pragma library

function check(fixture, value, description) {
    fixture.assertions++;
    if (!value)
        throw new Error(description);
}
