import Foundation
@testable import Tile3D

/// Sprites the way games have them: seen from the front or from the side, most of them with a dark outline.
enum StudioSample: String, CaseIterable, CustomStringConvertible {
    case hero, wizard, knight, slime, potion, chest, tree, fox

    static let colors: [Character: Int] = [
        "K": 0x231B38, "H": 0x9D5241, "h": 0x70393F, "S": 0xF3C095, "s": 0xD7906C, "W": 0xEBEFE2, "w": 0xC5CFCD, "B": 0x3A8AC7, "b": 0x2B5CA1,
        "G": 0xF7C34C, "g": 0xDA8D35, "L": 0x80554F, "l": 0x573A46, "P": 0x50536F, "p": 0x34344F, "R": 0xBC4746, "r": 0x852F45, "E": 0x66A84A, "e": 0x3A8150,
        "V": 0x5A6CB5, "v": 0x3D4587, "T": 0x9BA6B2, "t": 0x737A91, "C": 0x98DEE7, "c": 0x58B7DD, "O": 0xC17B4F, "o": 0xA4552F, "Y": 0xFDEC98
    ]

    var rows: [String] {
        switch self {
        case .hero: [
            ".....KKKKKK.....",
            "...KKHHHHHHKK...",
            "..KHHHHHHHHHHK..",
            ".KHHHHHHHHHHHHK.",
            ".KHHHHHHHHHHHHK.",
            ".KHHhHHhHhHHhHK.",
            ".KHhSShSSShShHK.",
            ".KHSSSSSSSSSSHK.",
            ".KhSKSSSSSSKShK.",
            ".KhSKSSSSSSKShK.",
            "..KSSSSSSSSSSK..",
            "..KsSSSrrSSSsK..",
            "...KKsSSSSsKK...",
            "...KBKKKKKKBK...",
            "..KBBBWWWWBBBK..",
            ".KBBKBBBBBBKBBK.",
            ".KBbKBBBBBBKbBK.",
            ".KSSKLLGGLLKSSK.",
            ".KSSKbBBBBbKSSK.",
            "..KKKbbbbbbKKK..",
            "...KPPPKKPPPK...",
            "...KPPPKKPPPK...",
            "...KLLLKKLLLK...",
            "...KKKKKKKKKK..."
        ]
        case .wizard: [
            "..........KKK.......",
            ".........KVVK.......",
            "........KVVvK.......",
            "........KVVvK.......",
            ".......KVVVvK.......",
            ".......KVVVVvK...KK.",
            "......KVVVVVvK..KCCK",
            "......KVVVVVvvK.KCcK",
            ".....KVVVVVVVvK.KccK",
            ".....KGGGGGGGGK..KK.",
            "..KKKVVVVVVVVvKKKOK.",
            ".KVVVVVVVVVVVVVvKOK.",
            "..KKKKSSSSSSKKKKKOK.",
            ".....KSKSSKSK...KOK.",
            ".....KSKSSKSK...KOK.",
            ".....KWSSSSWK...KOK.",
            "....KWWWWWWWWK..KOK.",
            "...KVKWWWWWWKVK.KOK.",
            "..KVVKWWWWWWKVVKKOK.",
            "..KVVVKWWWWKVVVVKSSK",
            "..KVvVVKWWKVVvVVKSSK",
            "..KSSKVVKKVVKKKKKOK.",
            "..KSSKVVVVVVK...KOK.",
            "...KKVVVVVVVVK..KOK.",
            "...KVVvVVVVvVVK.KOK.",
            "...KGGGGGGGGGGK.KOK.",
            "....KKKKKKKKKK...K.."
        ]
        case .knight: [
            ".........KKKK.............",
            "........KRRRRK............",
            "........KRRrKK.........K..",
            ".......KKTTTTKK.......KWK.",
            "......KTTTTTTTTK......KWK.",
            ".....KTTTTTTTTTTK.....KWK.",
            ".....KTTTTTTTTTTK.....KWK.",
            ".....KTKKKKKKKKTK.....KWK.",
            ".....KTKSKSSKSKTK.....KWK.",
            ".....KTKSKSSKSKTK.....KWK.",
            ".....KtTKSSSSKTtK.....KWK.",
            "......KtTTTTTTtK......KWK.",
            ".KKKKKKKKKKKKKKKKK...KKKKK",
            "KRRRRRRKTTTTTTKTTTK..KGGGK",
            "KRRGRRRKTTTTTTKTTTTKKKKLK.",
            "KRGGGRRKTTTTTTKKtTTTTTSLK.",
            "KRRGRRRKtTTTTtK.KKtTTTSLK.",
            "KRRGRRRKLLGGLLK...KKKKKLK.",
            "KKRRRRKKTTTTTTK.......KKK.",
            ".KKRRKKtttttttK...........",
            "...KKKtttKKtttK...........",
            "......KTTKKTTTK...........",
            "......KTTKKTTTK...........",
            "......KtttKKttK...........",
            "......KKKKKKKKK..........."
        ]
        case .slime: [
            ".....KKKKKK.....",
            "...KKEEEEEEKK...",
            "..KEEYYEEEEEEK..",
            ".KEEYEEEEEEEEEK.",
            ".KEEEEEEEEEEEEK.",
            "KEEEKKEEEEKKEEEK",
            "KEEEKWEEEEKWEEEK",
            "KEEEKKEEEEKKEEEK",
            "KEEEEEEKKEEEEEEK",
            "KeEEEEEEEEEEEEeK",
            ".KeeEEEEEEEEeeK.",
            "..KKKKKKKKKKKK.."
        ]
        case .potion: [
            "....KKKK....",
            "....KOOK....",
            "...KKooKK...",
            "...KwWWwK...",
            "....KWwK....",
            "....KWwK....",
            "...KWWwwK...",
            "..KWWWWwwK..",
            ".KWRRRRRRwK.",
            ".KRRYRRRRRK.",
            ".KRYRRRRRRK.",
            ".KRRRRRRRrK.",
            ".KrRRRRRRrK.",
            "..KrRRRRrK..",
            "...KrrrrK...",
            "....KKKK...."
        ]
        case .chest: [
            "..KKKKKKKKKKKK..",
            ".KOOOOOOOOOOOOK.",
            "KGOOOOOOOOOOOOGK",
            "KGOOOOOOOOOOOOGK",
            "KGooooooooooooGK",
            "KGGGGGGGGGGGGGGK",
            "KKKKKKGGGGKKKKKK",
            "KGOOOOGKKGOOOOGK",
            "KGOOOOGKKGOOOOGK",
            "KGOOOOGGGGOOOOGK",
            "KGOOOOOOOOOOOOGK",
            "KGooooooooooooGK",
            "KGGGGGGGGGGGGGGK",
            "KKKKKKKKKKKKKKKK"
        ]
        case .tree: [
            "......KKKKKK......",
            "....KKEEEEEEKK....",
            "...KEEEEEEEEEEK...",
            "..KEEYEEEEEEEEEK..",
            ".KEEYEEEEEREEEEEK.",
            ".KEEEEEEEEEEEEEeK.",
            "KEEEEREEEEEEEEEEeK",
            "KEEEEEEEEEEEREEEeK",
            "KEEEEEEEEEEEEEEEeK",
            "KEEEEEEEREEEEEEeeK",
            ".KEEREEEEEEEEEEeK.",
            ".KeEEEEEEEEEREeeK.",
            "..KeeEEEEEEEeeeK..",
            "...KKeeeeeeeeKK...",
            ".....KKKKKKKK.....",
            "......KOOooK......",
            "......KOOooK......",
            "......KOOooK......",
            "......KOOooK......",
            ".....KOOOoooK.....",
            ".....KKKKKKKK....."
        ]
        // It looks to the right.
        case .fox: [
            "................K..K...",
            "...............KOKKOK..",
            ".KK............KOOOOK..",
            "KWWK..........KOOOOOOK.",
            "KWOOK.........KOOOKOOK.",
            "KOOOOK........KOOOOOWWK",
            ".KOOOOKKKKKKKKKOOOWWWKK",
            ".KOOOOOOOOOOOOOOOWWWK..",
            "..KOOOOOOOOOOOOOOWWK...",
            "...KKOOOOOOOOOOOWWK....",
            ".....KOOOOOOOOOOWWK....",
            ".....KOOOWWWWWOOOK.....",
            ".....KOOKKKKKKKOOK.....",
            ".....KOOK.....KOOK.....",
            ".....KLLK.....KLLK.....",
            ".....KKKK.....KKKK....."
        ]
        }
    }

    var image: PixelImage {
        var image = PixelImage(width: rows[0].count, height: rows.count)
        for (y, row) in rows.enumerated() {
            for (x, letter) in row.enumerated() {
                guard let color = Self.colors[letter] else { continue }
                image[x, y] = RGBA(r: UInt8(color >> 16), g: UInt8(color >> 8 & 255), b: UInt8(color & 255), a: 255)
            }
        }
        return image
    }
    var description: String { rawValue }
}
