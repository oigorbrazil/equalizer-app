// System Sound engine: second-order filter design and processing.
#include "OpusDsp.h"

#include <cmath>

namespace opus
{
	namespace
	{
		const double pi = 3.14159265358979323846;
		const double ln2 = 0.69314718055994530942;
	}

	bool hasGain(Shape shape)
	{
		return shape == Shape::Peak || shape == Shape::LowShelf || shape == Shape::HighShelf;
	}

	Coefficients design(const FilterSpec& spec, double sampleRate)
	{
		Coefficients out;
		if (!(sampleRate > 0.0))
			return out;

		const bool shelf = spec.shape == Shape::LowShelf || spec.shape == Shape::HighShelf;
		const double gain = hasGain(spec.shape) ? spec.gain : 0.0;
		// amplitude: square root of the linear gain for peak and shelves
		const double amp = std::pow(10.0, gain / (hasGain(spec.shape) ? 40.0 : 20.0));

		double frequency = spec.frequency;
		if (shelf && spec.cornerFrequency)
		{
			// move the midpoint so the given frequency is where the shelf starts
			double slope = spec.width;
			if (spec.widthKind == Width::Q)
			{
				const double q = spec.width;
				slope = 1.0 / ((1.0 / (q * q) - 2.0) / (amp + 1.0 / amp) + 1.0);
			}
			const double shift = std::pow(10.0, std::fabs(gain) / 80.0 / slope);
			frequency = spec.shape == Shape::LowShelf ? frequency * shift : frequency / shift;
		}

		const double nyquist = sampleRate * 0.5;
		if (!(frequency > 0.0))
			frequency = 1.0;
		if (frequency > nyquist * 0.9999)
			frequency = nyquist * 0.9999;

		const double w = 2.0 * pi * frequency / sampleRate;
		const double sw = std::sin(w);
		const double cw = std::cos(w);

		double alpha;
		if (spec.widthKind == Width::Slope && shelf)
			alpha = sw / 2.0 * std::sqrt((amp + 1.0 / amp) * (1.0 / spec.width - 1.0) + 2.0);
		else if (spec.widthKind == Width::Octaves && !shelf)
			alpha = sw * std::sinh(ln2 / 2.0 * spec.width * w / sw);
		else
			alpha = sw / (2.0 * spec.width);

		double b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0;
		switch (spec.shape)
		{
		case Shape::Peak:
			b0 = 1.0 + alpha * amp;
			b1 = -2.0 * cw;
			b2 = 1.0 - alpha * amp;
			a0 = 1.0 + alpha / amp;
			a1 = -2.0 * cw;
			a2 = 1.0 - alpha / amp;
			break;
		case Shape::LowPass:
			b0 = (1.0 - cw) / 2.0;
			b1 = 1.0 - cw;
			b2 = (1.0 - cw) / 2.0;
			a0 = 1.0 + alpha;
			a1 = -2.0 * cw;
			a2 = 1.0 - alpha;
			break;
		case Shape::HighPass:
			b0 = (1.0 + cw) / 2.0;
			b1 = -(1.0 + cw);
			b2 = (1.0 + cw) / 2.0;
			a0 = 1.0 + alpha;
			a1 = -2.0 * cw;
			a2 = 1.0 - alpha;
			break;
		case Shape::BandPass:
			// constant 0 dB peak gain
			b0 = alpha;
			b1 = 0.0;
			b2 = -alpha;
			a0 = 1.0 + alpha;
			a1 = -2.0 * cw;
			a2 = 1.0 - alpha;
			break;
		case Shape::Notch:
			b0 = 1.0;
			b1 = -2.0 * cw;
			b2 = 1.0;
			a0 = 1.0 + alpha;
			a1 = -2.0 * cw;
			a2 = 1.0 - alpha;
			break;
		case Shape::AllPass:
			b0 = 1.0 - alpha;
			b1 = -2.0 * cw;
			b2 = 1.0 + alpha;
			a0 = 1.0 + alpha;
			a1 = -2.0 * cw;
			a2 = 1.0 - alpha;
			break;
		case Shape::LowShelf:
		{
			const double root = 2.0 * std::sqrt(amp) * alpha;
			b0 = amp * ((amp + 1.0) - (amp - 1.0) * cw + root);
			b1 = 2.0 * amp * ((amp - 1.0) - (amp + 1.0) * cw);
			b2 = amp * ((amp + 1.0) - (amp - 1.0) * cw - root);
			a0 = (amp + 1.0) + (amp - 1.0) * cw + root;
			a1 = -2.0 * ((amp - 1.0) + (amp + 1.0) * cw);
			a2 = (amp + 1.0) + (amp - 1.0) * cw - root;
			break;
		}
		case Shape::HighShelf:
		{
			const double root = 2.0 * std::sqrt(amp) * alpha;
			b0 = amp * ((amp + 1.0) + (amp - 1.0) * cw + root);
			b1 = -2.0 * amp * ((amp - 1.0) + (amp + 1.0) * cw);
			b2 = amp * ((amp + 1.0) + (amp - 1.0) * cw - root);
			a0 = (amp + 1.0) - (amp - 1.0) * cw + root;
			a1 = 2.0 * ((amp - 1.0) - (amp + 1.0) * cw);
			a2 = (amp + 1.0) - (amp - 1.0) * cw - root;
			break;
		}
		}

		if (!(std::fabs(a0) > 0.0) || !std::isfinite(a0))
			return Coefficients();

		out.b0 = b0 / a0;
		out.b1 = b1 / a0;
		out.b2 = b2 / a0;
		out.a1 = a1 / a0;
		out.a2 = a2 / a0;
		if (!std::isfinite(out.b0) || !std::isfinite(out.b1) || !std::isfinite(out.b2) || !std::isfinite(out.a1) || !std::isfinite(out.a2))
			return Coefficients();
		return out;
	}

	double responseDb(const Coefficients& c, double frequency, double sampleRate)
	{
		// |H(e^jw)|^2 evaluated with phi = sin^2(w/2) for good precision at low frequencies
		const double s = std::sin(pi * frequency / sampleRate);
		const double phi = s * s;
		const double b0 = c.b0, b1 = c.b1, b2 = c.b2, a0 = 1.0, a1 = c.a1, a2 = c.a2;
		const double num = (b0 + b1 + b2) * (b0 + b1 + b2) - 4.0 * (b0 * b1 + 4.0 * b0 * b2 + b1 * b2) * phi + 16.0 * b0 * b2 * phi * phi;
		const double den = (a0 + a1 + a2) * (a0 + a1 + a2) - 4.0 * (a0 * a1 + 4.0 * a0 * a2 + a1 * a2) * phi + 16.0 * a0 * a2 * phi * phi;
		if (!(den > 0.0) || !(num > 0.0))
			return -300.0;
		return 10.0 * std::log10(num / den);
	}
}
