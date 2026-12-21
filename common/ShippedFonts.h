#pragma once

#include <QString>

namespace ShippedFonts {

// The family of the Inter files in fonts/, which the island and the settings app load.
inline QString textFamily()
{
    return QStringLiteral("Inter");
}

} // namespace ShippedFonts
