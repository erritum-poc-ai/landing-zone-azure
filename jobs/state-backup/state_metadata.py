"""Read required metadata from Terraform state without materializing its JSON."""

import json

MAX_JSON_DEPTH = 128
MAX_METADATA_TOKEN_BYTES = 1024

_HEX_DIGITS = frozenset(b"0123456789abcdefABCDEF")
_JSON_WHITESPACE = frozenset(b" \t\r\n")
_SIMPLE_ESCAPES = frozenset(b'"\\/bfnrt')


def read_state_metadata(data):
    """Return a state's top-level serial and lineage using bounded allocations."""
    index = _space(data, 0)
    if index >= len(data) or data[index] != ord("{"):
        raise ValueError("invalid Terraform state JSON")

    serial_start = serial_end = None
    lineage_start = lineage_end = None
    index = _space(data, index + 1)
    if index < len(data) and data[index] == ord("}"):
        index += 1
    else:
        while True:
            key_start = index
            key_end = _string(data, key_start)

            index = _space(data, key_end)
            if index >= len(data) or data[index] != ord(":"):
                raise ValueError("invalid Terraform state JSON")
            value_start = _space(data, index + 1)
            value_end = _value(data, value_start, 2)

            if _key_is(data, key_start, key_end, b"serial"):
                serial_start, serial_end = value_start, value_end
            elif _key_is(data, key_start, key_end, b"lineage"):
                lineage_start, lineage_end = value_start, value_end

            index = _space(data, value_end)
            if index >= len(data):
                raise ValueError("invalid Terraform state JSON")
            if data[index] == ord("}"):
                index += 1
                break
            if data[index] != ord(","):
                raise ValueError("invalid Terraform state JSON")
            index = _space(data, index + 1)

    if _space(data, index) != len(data):
        raise ValueError("invalid Terraform state JSON")
    if serial_start is None:
        raise ValueError("Terraform state has an invalid serial")
    serial = _metadata_value(data, serial_start, serial_end)
    if type(serial) is not int:  # bool is not a valid state serial
        raise ValueError("Terraform state has an invalid serial")
    if lineage_start is None:
        raise ValueError("Terraform state has an invalid lineage")
    lineage = _metadata_value(data, lineage_start, lineage_end)
    # The lineage is also sent as an Azure blob metadata header.
    if not isinstance(lineage, str) or not lineage or not lineage.isascii() or not lineage.isprintable():
        raise ValueError("Terraform state has an invalid lineage")
    return serial, lineage


def _metadata_value(data, start, end):
    if end - start > MAX_METADATA_TOKEN_BYTES:
        raise ValueError("Terraform state metadata exceeds its size limit")
    return json.loads(data[start:end])


def _space(data, index):
    while index < len(data) and data[index] in _JSON_WHITESPACE:
        index += 1
    return index


def _key_is(data, start, end, expected):
    """Compare a validated JSON key with an ASCII name without decoding it."""
    index = start + 1
    expected_index = 0
    while index < end - 1 and expected_index < len(expected):
        token = data[index]
        if token == ord("\\"):
            if data[index + 1] != ord("u"):
                return False
            token = (
                (_hex_value(data[index + 2]) << 12)
                | (_hex_value(data[index + 3]) << 8)
                | (_hex_value(data[index + 4]) << 4)
                | _hex_value(data[index + 5])
            )
            index += 6
        else:
            index += 1
        if token != expected[expected_index]:
            return False
        expected_index += 1
    return index == end - 1 and expected_index == len(expected)


def _hex_value(byte):
    if ord("0") <= byte <= ord("9"):
        return byte - ord("0")
    if ord("A") <= byte <= ord("F"):
        return byte - ord("A") + 10
    return byte - ord("a") + 10


def _value(data, index, depth):
    if depth > MAX_JSON_DEPTH or index >= len(data):
        raise ValueError("invalid Terraform state JSON")
    token = data[index]
    if token == ord('"'):
        return _string(data, index)
    if token == ord("{"):
        return _object(data, index, depth)
    if token == ord("["):
        return _array(data, index, depth)
    if token == ord("-") or ord("0") <= token <= ord("9"):
        return _number(data, index)
    for literal in (b"true", b"false", b"null"):
        if _matches(data, index, literal):
            return index + len(literal)
    raise ValueError("invalid Terraform state JSON")


def _matches(data, index, expected):
    if index + len(expected) > len(data):
        return False
    return all(data[index + offset] == byte for offset, byte in enumerate(expected))


def _object(data, index, depth):
    index = _space(data, index + 1)
    if index < len(data) and data[index] == ord("}"):
        return index + 1
    while True:
        index = _string(data, index)
        index = _space(data, index)
        if index >= len(data) or data[index] != ord(":"):
            raise ValueError("invalid Terraform state JSON")
        index = _space(data, index + 1)
        index = _value(data, index, depth + 1)
        index = _space(data, index)
        if index >= len(data):
            raise ValueError("invalid Terraform state JSON")
        if data[index] == ord("}"):
            return index + 1
        if data[index] != ord(","):
            raise ValueError("invalid Terraform state JSON")
        index = _space(data, index + 1)


def _array(data, index, depth):
    index = _space(data, index + 1)
    if index < len(data) and data[index] == ord("]"):
        return index + 1
    while True:
        index = _value(data, index, depth + 1)
        index = _space(data, index)
        if index >= len(data):
            raise ValueError("invalid Terraform state JSON")
        if data[index] == ord("]"):
            return index + 1
        if data[index] != ord(","):
            raise ValueError("invalid Terraform state JSON")
        index = _space(data, index + 1)


def _number(data, index):
    if data[index] == ord("-"):
        index += 1
        if index >= len(data):
            raise ValueError("invalid Terraform state JSON")
    if data[index] == ord("0"):
        index += 1
    elif ord("1") <= data[index] <= ord("9"):
        index += 1
        while index < len(data) and ord("0") <= data[index] <= ord("9"):
            index += 1
    else:
        raise ValueError("invalid Terraform state JSON")
    if index < len(data) and data[index] == ord("."):
        index += 1
        if index >= len(data) or not ord("0") <= data[index] <= ord("9"):
            raise ValueError("invalid Terraform state JSON")
        while index < len(data) and ord("0") <= data[index] <= ord("9"):
            index += 1
    if index < len(data) and data[index] in (ord("e"), ord("E")):
        index += 1
        if index < len(data) and data[index] in (ord("+"), ord("-")):
            index += 1
        if index >= len(data) or not ord("0") <= data[index] <= ord("9"):
            raise ValueError("invalid Terraform state JSON")
        while index < len(data) and ord("0") <= data[index] <= ord("9"):
            index += 1
    return index


def _string(data, index):
    if index >= len(data) or data[index] != ord('"'):
        raise ValueError("invalid Terraform state JSON")
    index += 1
    while index < len(data):
        token = data[index]
        if token == ord('"'):
            return index + 1
        if token == ord("\\"):
            index += 1
            if index >= len(data):
                raise ValueError("invalid Terraform state JSON")
            escape = data[index]
            if escape == ord("u"):
                if (
                    index + 4 >= len(data)
                    or data[index + 1] not in _HEX_DIGITS
                    or data[index + 2] not in _HEX_DIGITS
                    or data[index + 3] not in _HEX_DIGITS
                    or data[index + 4] not in _HEX_DIGITS
                ):
                    raise ValueError("invalid Terraform state JSON")
                index += 5
            elif escape in _SIMPLE_ESCAPES:
                index += 1
            else:
                raise ValueError("invalid Terraform state JSON")
        elif token < 0x20:
            raise ValueError("invalid Terraform state JSON")
        elif token < 0x80:
            index += 1
        else:
            index = _utf8(data, index)
    raise ValueError("invalid Terraform state JSON")


def _utf8(data, index):
    first = data[index]
    if 0xC2 <= first <= 0xDF:
        if index + 1 < len(data) and _continuation(data[index + 1]):
            return index + 2
    elif 0xE0 <= first <= 0xEF:
        if index + 2 < len(data):
            second, third = data[index + 1], data[index + 2]
            second_valid = 0xA0 <= second <= 0xBF if first == 0xE0 else 0x80 <= second <= 0xBF
            if first == 0xED:
                second_valid = 0x80 <= second <= 0x9F
            if second_valid and _continuation(third):
                return index + 3
    elif 0xF0 <= first <= 0xF4:
        if index + 3 < len(data):
            second, third, fourth = data[index + 1], data[index + 2], data[index + 3]
            second_valid = 0x90 <= second <= 0xBF if first == 0xF0 else 0x80 <= second <= 0xBF
            if first == 0xF4:
                second_valid = 0x80 <= second <= 0x8F
            if second_valid and _continuation(third) and _continuation(fourth):
                return index + 4
    raise ValueError("invalid Terraform state JSON")


def _continuation(byte):
    return 0x80 <= byte <= 0xBF
