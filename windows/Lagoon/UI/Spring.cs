using System;

namespace Lagoon.UI;

/// <summary>A value that moves to its target like a spring.</summary>
public sealed class Spring
{
    private double _response = 0.35, _damping = 0.8, _velocity;

    public Spring(double value) => Value = Target = value;

    public double Value { get; private set; }
    public double Target { get; private set; }
    public bool Moving => Math.Abs(Target - Value) > 0.001 || Math.Abs(_velocity) > 0.01;

    /// <param name="target">Where to go.</param>
    /// <param name="response">Roughly how long it takes, in seconds.</param>
    /// <param name="damping">1 = no overshoot, lower = bouncier.</param>
    public void To(double target, double response, double damping)
    {
        Target = target;
        _response = response;
        _damping = damping;
    }

    public void Jump(double value)
    {
        Value = Target = value;
        _velocity = 0;
    }

    public void Kick(double velocity) => _velocity += velocity;

    public void Step(double seconds)
    {
        if (!Moving)
        {
            Jump(Target);
            return;
        }
        var omega = 2 * Math.PI / _response;
        const double slice = 0.002;
        for (var left = seconds; left > 0; left -= slice)
        {
            var dt = Math.Min(slice, left);
            _velocity += (omega * omega * (Target - Value) - 2 * _damping * omega * _velocity) * dt;
            Value += _velocity * dt;
        }
    }
}
