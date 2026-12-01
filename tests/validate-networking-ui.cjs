const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const ui = JSON.parse(fs.readFileSync(path.join(process.argv[2] || path.join(__dirname, '..', 'package'), 'createUiDefinition.json'), 'utf8'));
const networking = ui.parameters.steps.find(step => step.name === 'networkingConfig');
const controls = Object.fromEntries(networking.elements.map(control => [control.name, control]));
const registry = ui.parameters.steps.find(step => step.name === 'containerRegistryConfig');
const hosting = ui.parameters.steps.find(step => step.name === 'hostingConfig');
const hostingControls = Object.fromEntries(hosting.elements.map(control => [control.name, control]));

// Check expression semantics locally; full portal compatibility still requires Sandbox verification.
function evaluate(expression, state) {
    let source = expression.slice(1, -1);
    assert.doesNotMatch(source.replace(/'(?:''|[^'])*'/g, "''"), /\)\s*\[/,
        'The portal Sandbox converter rejects array indexing on function results; use first(skip(...)).');
    if (source.startsWith('if(')) {
        const args = [];
        let depth = 0;
        let quoted = false;
        let start = 3;
        for (let i = start; i < source.length - 1; i++) {
            const char = source[i];
            if (char === "'") quoted = !quoted;
            if (quoted) continue;
            if (char === '(' || char === '[') depth++;
            if (char === ')' || char === ']') depth--;
            if (char === ',' && depth === 0) {
                args.push(source.slice(start, i));
                start = i + 1;
            }
        }
        args.push(source.slice(start, -1));
        assert.equal(args.length, 3, 'Expected one outer if(condition, trueValue, falseValue)');
        source = `(${args[0]} ? ${args[1]} : ${args[2]})`;
    }
    return vm.runInNewContext(source, {
        steps: name => state[name],
        and: (...values) => values.every(Boolean),
        or: (...values) => values.some(Boolean),
        not: value => !value,
        equals: (a, b) => a === b,
        greaterOrEquals: (a, b) => a >= b,
        lessOrEquals: (a, b) => a <= b,
        contains: (collection, value) => collection.includes(value),
        empty: value => value.length === 0,
        first: values => values[0],
        last: values => values.at(-1),
        length: value => value.length,
        split: (value, delimiter) => value.split(delimiter),
        skip: (value, count) => value.slice(count),
        startsWith: (value, prefix) => value.startsWith(prefix),
        // Create UI Definition uses inclusive endpoints, unlike ARM's start/count form.
        range: (start, end) => Array.from({ length: end - start + 1 }, (_, i) => start + i),
        map: (values, callback) => values.map(callback),
        filter: (values, callback) => values.filter(callback),
        string: String,
        int: value => {
            assert.match(String(value), /^\d+$/, 'UI attempted an unsafe numeric conversion');
            return Number(value);
        },
        parse: JSON.parse,
        add: (a, b) => a + b,
        sub: (a, b) => a - b,
        mul: (a, b) => a * b,
        mod: (a, b) => a % b,
    }, { timeout: 1000 });
}

assert.equal(controls.enablePrivateNetworking.type, 'Microsoft.Common.CheckBox');
assert.equal(controls.enablePrivateNetworking.defaultValue, false);
assert.equal(controls.vnetAddressPrefix.defaultValue, '10.0.0.0/15');
assert.equal(controls.vnetAddressPrefix.constraints.required, true);
assert.equal(hostingControls.aksObservabilityTier.defaultValue, 'Container Insights and control-plane logs');
assert.equal(hostingControls.aksMinimumNodeCount.defaultValue, '1');
assert.equal(hostingControls.aksMaximumNodeCount.defaultValue, '3');

const state = {
    networkingConfig: { enablePrivateNetworking: true, vnetAddressPrefix: '' },
    containerRegistryConfig: { containerRegistrySku: 'Standard' },
};
assert.throws(() => evaluate("[equals(parse('[1,2]')[0], 1)]", state), /Sandbox converter rejects array indexing/);
const validation = controls.vnetAddressPrefix.constraints.validations.find(rule => rule.isValid).isValid;
const cidrRegex = new RegExp(controls.vnetAddressPrefix.constraints.validations.find(rule => rule.regex).regex);
for (const prefix of [...Array.from({ length: 8 }, (_, i) => `10.0.0.0/${i + 8}`), '10.24.0.0/15', '10.254.0.0/15', '172.16.0.0/12', '172.30.0.0/15']) {
    state.networkingConfig.vnetAddressPrefix = prefix;
    assert.equal(cidrRegex.test(prefix), true, `Valid UI CIDR rejected by regex: ${prefix}`);
    assert.equal(evaluate(validation, state), true, `Valid UI CIDR rejected: ${prefix}`);
}
for (const prefix of [...Array.from({ length: 7 }, (_, i) => `10.0.0.0/${i + 16}`), '10.0.0.0/7', '10.25.0.0/15', '10.0.0.1/15', '10.256.0.0/15', '8.8.0.0/15', '10.0.0.0/23', '10.0.0.0/24', '172.16.0.0/11', '172.31.0.0/15', '192.168.0.0/15', '192.168.0.0/16', '10.00.0.0/15', '10.0.0.0/015', '::/15', 'invalid', '', '10.0.0.0/15/16', '10.0.0/15', '10.0.0.0.0/15']) {
    state.networkingConfig.vnetAddressPrefix = prefix;
    assert.equal(evaluate(validation, state), false, `Invalid UI CIDR accepted: ${prefix}`);
}
for (const prefix of [7, 16, 17, 18, 19, 20, 21, 22]) {
    assert.equal(cidrRegex.test(`10.0.0.0/${prefix}`), false, `Out-of-range UI prefix accepted by regex: /${prefix}`);
}
for (const enabled of [false, true]) {
    state.networkingConfig = { enablePrivateNetworking: enabled, vnetAddressPrefix: enabled ? '172.30.0.0/15' : '' };
    assert.equal(evaluate(ui.parameters.outputs.enablePrivateNetworking, state), enabled);
    assert.equal(evaluate(ui.parameters.outputs.vnetAddressPrefix, state), enabled ? '172.30.0.0/15' : '10.0.0.0/15');
    assert.equal(evaluate(ui.parameters.outputs.containerRegistrySku, state), enabled ? 'Premium' : 'Standard');
    assert.equal(evaluate(controls.vnetAddressPrefix.visible, state), enabled);
    assert.equal(evaluate(controls.privateNetworkingNotice.visible, state), enabled);
    assert.equal(evaluate(registry.elements.find(control => control.name === 'containerRegistrySku').visible, state), !enabled);
    assert.equal(evaluate(registry.elements.find(control => control.name === 'privateRegistryNotice').visible, state), enabled);
}
state.hostingConfig = {
    aksObservabilityTier: 'Logs',
    aksSystemNodeVmSize: 'Standard_D4as_v5',
    aksUserNodeVmSize: 'Standard_D4as_v5',
    aksMinimumNodeCount: '1',
    aksMaximumNodeCount: '3',
};
assert.equal(evaluate(ui.parameters.outputs.aksObservabilityTier, state), 'Logs');
assert.equal(evaluate(ui.parameters.outputs.aksMinimumNodeCount, state), 1);
assert.equal(evaluate(ui.parameters.outputs.aksMaximumNodeCount, state), 3);
console.log('PASS: Marketplace AKS UI outputs, CIDR expression semantics, safe malformed-input handling, visibility, and effective registry tier.');
