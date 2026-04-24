# Versus Protected Hook for Uniswap

This repo implements the hook contract that helps liquidity providers hedge impermanent loss in a Uniswap v4 pool by routing a portion of LP trading fees into the Versus hedging market.

Specifically, swap fees are split across LP, protocol, and operator shares. The operator claims the accumulated hook fee and supplies it as No-side hedge liquidity in the corresponding Versus market, turning part of LP fee earnings into automated downside hedge exposure.
