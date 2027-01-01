// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

enum GrampsXMLTests {
    static func run() throws {
        let xml = """
        <!DOCTYPE database PUBLIC "-//Gramps//DTD Gramps XML 1.7.2//EN" "http://gramps-project.org/xml/1.7.2/grampsxml.dtd">
        <database xmlns="http://gramps-project.org/xml/1.7.2/">
          <people>
            <person handle="_p" id="I2">
              <name><first>Anne &amp; May</first><surname prefix="de">Lee</surname><suffix>Jr</suffix></name>
              <name alt="1"><first>Ignored</first></name>
              <eventref hlink="_birth" role="Primary"/><parentin hlink="_f"/>
            </person>
            <person handle="_child" id="I3"><childof hlink="_f"/></person>
          </people>
          <families>
            <family handle="_f" id="F5">
              <mother hlink="_p"/><childref hlink="_child"/><eventref hlink="_wedding" role="Family"/>
            </family>
          </families>
          <events>
            <event handle="_birth"><type>Birth</type><dateval val="1776" type="about"/></event>
            <event handle="_wedding"><type>Marriage</type><daterange start="1799" stop="1800"/>
              <place hlink="_town"/></event>
          </events>
          <places><placeobj handle="_town"><pname value="Town &amp; district"/></placeobj></places>
        </database>
        """
        let tree = try Tree(data: Data(xml.utf8))
        precondition(tree.people.count == 2 && tree.events.count == 2)
        precondition(tree.people["I2"]?.name == "Anne & May de Lee Jr")
        precondition(tree.people["I2"]?.birth == "ABT 1776")
        precondition(tree.people["I3"]?.parents == ["I2"])
        precondition(tree.families.first?.marriage == "BET 1799 AND 1800")
        precondition(tree.families.first?.place == "Town & district")
        for invalid in [
            "<database/>", String(xml.dropLast(2)),
            xml.replacingOccurrences(of: "database", with: "tree"),
            xml.replacingOccurrences(of: "handle=\"_p\"", with: "handle=\"_child\""),
            xml.replacingOccurrences(of: "hlink=\"_town\"", with: "hlink=\"unknown\""),
            xml.replacingOccurrences(of: "hlink=\"_p\"", with: "hlink=\"unknown\""),
            xml.replacingOccurrences(of: "hlink=\"_birth\"", with: "hlink=\"unknown\""),
            xml.replacingOccurrences(of: "I3", with: "I2"),
            "<!DOCTYPE database [<!ENTITY x SYSTEM 'file:///no'>]><database><people><person handle='p'/></people></database>"
        ] {
            precondition((try? GrampsXML.gedcom(Data(invalid.utf8))) == nil)
        }
    }
}
