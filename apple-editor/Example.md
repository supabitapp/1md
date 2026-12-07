# Field notes

Meet at the **north steps** an hour before low tide. Bring the *blue guide*.

- Binoculars
- [ ] Pack the thermos
- [x] Check the tide chart

> Leave the tide pools as you found them.

## Tide table

| Beach | Low tide |
| :--- | ---: |
| North | 8:40 |
| South | 9:10 |

The ==bright band== marks the waterline. Use `tide --today` to check the forecast.

## Wave period

The relationship is $v = f\lambda$.

$$
T = \frac{1}{f}
$$

```mermaid
flowchart LR
    Beach --> Cove --> Headland
```

```swift
let period = 1.0 / frequency
```
